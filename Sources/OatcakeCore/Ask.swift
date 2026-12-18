// Ask: questions about your meetings, answered by the model on this Mac. The meeting that's open is
// put in front of the model whole (its summary, to-dos, your notes and the transcript), so nearly
// every question is answered from the words that were said. The model is first asked whether the
// question reaches beyond that meeting. If it does, or if asked from Home, Oatcake searches for
// the names and topics the model gives and adds what it finds: summaries, to-dos and the transcript
// lines that match. (A conversation's first question from Home, when search by meaning can help,
// is searched for by its own words, without asking the model first.) The other meetings can be
// narrowed to one folder's, one category's or one person's, or left out so only the open meeting is
// read (AskScope). The model never opens a file or runs anything: it only sees the text it's handed.

import Foundation

/// A question already answered in this conversation.
public struct AskExchange: Sendable, Equatable {
    public var question: String
    public var answer: String
    public init(question: String, answer: String) {
        self.question = question
        self.answer = answer
    }
}

/// Which of the other meetings Ask may draw on. The meeting that's open is read whichever this is.
public enum AskScope: Equatable, Hashable, Sendable {
    /// Every saved meeting.
    case everything
    /// The meetings in one folder (its path inside the Meetings folder) and in the folders inside it.
    case folder(String)
    /// The meetings in one category (MeetingMeta.category), whatever its capitals and accents.
    case category(String)
    /// The meetings one person took part in, going by the participants each meeting.json lists.
    case person(String)
    /// None of the others: only the meeting that's open is read.
    case thisMeeting

    /// What a conversation starts on: the open meeting alone, as that's what a question asked
    /// beside it is most often about; on a folder's page (`folder`), that folder; or else every meeting.
    public static func starting(meetingOpen: Bool, folder: String? = nil) -> AskScope {
        if meetingOpen { return .thisMeeting }
        if let folder, !folder.isEmpty { return .folder(folder) }
        return .everything
    }

    /// What it becomes with no meeting open. This meeting would have nothing to read, so it widens
    /// to every meeting; the others don't depend on a meeting being open.
    public var withoutOpenMeeting: AskScope {
        self == .thisMeeting ? .everything : self
    }

    /// What Ask's pop-up calls it.
    public var label: String {
        switch self {
        case .everything: "All meetings"
        case .folder(let path): "Folder: \(folderName(path))"
        case .category(let name): "Category: \(name)"
        case .person(let name): "Person: \(name.trimmed)"
        case .thisMeeting: "This meeting"
        }
    }

    /// Those of `meetings` it takes in.
    public func narrowed(_ meetings: [TreeNode]) -> [TreeNode] {
        switch self {
        case .thisMeeting: return []
        case .everything: return meetings
        // "" is the Meetings folder itself.
        case .folder(let path): return path.isEmpty ? meetings : meetings.filter { $0.path.hasPrefix(path + "/") }
        case .category(let name): return meetings.filter { $0.category.map { sameTag($0, name) } == true }
        case .person(let name):
            let wanted = personKey(name)
            return wanted.isEmpty ? [] : meetings.filter { $0.participants.contains { personKey($0) == wanted } }
        }
    }

    /// Said in place of an answer, from Home, when it takes in no meeting at all: there's nothing to
    /// give the model.
    var nothingToRead: String {
        switch self {
        case .everything: "There are no saved meetings to search yet."
        case .folder(let path): "There are no saved meetings in the “\(folderName(path))” folder. Choose All meetings to look through everything."
        case .category(let name): "There are no saved meetings in the “\(name)” category. Choose All meetings to look through everything."
        case .person(let name): "There are no saved meetings that \(name.trimmed) took part in. Choose All meetings to look through everything."
        case .thisMeeting: thisMeetingClosed
        }
    }

    /// Said in place of an answer, from Home, when none of its meetings has the words searched for.
    var nothingFound: String {
        switch self {
        case .thisMeeting: thisMeetingClosed
        case .everything: "I couldn’t find a saved meeting that matches. Try adding a name, meeting title or topic."
        case .folder(let path):
            "I couldn’t find a meeting in the “\(folderName(path))” folder that matches. Try adding a name, meeting title or topic, or choose All meetings to look through everything."
        case .category(let name):
            "I couldn’t find a meeting in the “\(name)” category that matches. Try adding a name, meeting title or topic, or choose All meetings to look through everything."
        case .person(let name):
            "I couldn’t find a meeting that \(name.trimmed) took part in that matches. Try adding a meeting title or topic, or choose All meetings to look through everything."
        }
    }
}

private func folderName(_ path: String) -> String { (path as NSString).lastPathComponent }

/// This meeting chosen with none open. The app widens it to All meetings when you leave a meeting
/// (withoutOpenMeeting), so this is only said if a question gets past that.
private let thisMeetingClosed = "There’s no meeting open to ask about. Open one, or choose All meetings to look through everything."


/**
 * The people Ask's pop-up offers: those who took part in the most of `meetings`, the most first and
 * A–Z among equals, `limit` at most. For one meeting, that's its participants. A name is written as
 * it's first met. `me` is left out: nearly every meeting is yours.
 */
public func askPeople(_ meetings: [TreeNode], besides me: String, limit: Int = 12) -> [String] {
    peopleByMeetings(meetings, besides: me).prefix(limit).map(\.name)
}

/// What Ask says while a question waits for the model to finish another job's requests.
public let waitingForModelStep = "Waiting for the language model"

/**
 * A question as the queue for the model sees it (ModelServer): it goes before the background work
 * that's waiting, and while it waits for the job that has the model, it says so (`onStep`), with what
 * that job is doing when it says, in place of what it will do next. When its turn comes, the model
 * may still have to be started again for it, so it says it's waiting until it says what it's doing.
 */
func askJob(_ onStep: @escaping @Sendable (String) -> Void) -> ModelJob {
    ModelJob(doing: "answering another question", first: true) { wait in
        switch wait {
        case .behind(let doing): onStep(doing.map { "\(waitingForModelStep), which is \($0)" } ?? waitingForModelStep)
        case .over: onStep(waitingForModelStep)
        }
    }
}

/// Ask's rules wherever it's asked, during a call too (askDuringCall): whose words a line is, and
/// how to answer.
let checkWhoIsSpeaking = "A transcript line belongs to the person named at its start, so check who is speaking before you say that someone said or agreed to something."
let answerConcisely = "Answer in concise Markdown."

private func askSystem(_ config: Config) -> String {
    [
        "You answer \(config.myName)'s questions about their meetings, from the meetings written out below. Each one starts with a tag like [M1].",
        "Use only what the meetings say, and name who said or decided each thing. \(checkWhoIsSpeaking)",
        "After each point, cite where it comes from: the meeting's tag and the [mm:ss] time of the transcript line you rely on, like [M1 12:34], or the tag alone, like [M1], for something from \(config.todosEnabled ? "a summary, notes or to-dos" : "a summary or notes").",
        "If the meetings below don't answer the question, say so rather than guessing. \(answerConcisely)",
        config.jargonLine,
    ].filter { !$0.isEmpty }.joined(separator: " ")
}

/// Over the people's notes Ask is given: whose words they are, and how to say an answer draws on them.
private func askNotesHeading(_ config: Config) -> String {
    "Notes \(config.myName) keeps on people, in their own words rather than said in a meeting. When you use them, say so (\"from your notes on Jane Smith\") rather than giving a tag."
}

private let routeTask = """
    Don't answer the question yet. First: can it be answered from the meeting above alone, or does it reach beyond it, to earlier meetings, other meetings, or how something has gone over time?
    Reply as JSON: {"beyond": true or false, "search": [...]}. "search" is up to four short phrases to look for in the other meetings (a name, a project or a topic, one to three words each), and [] when "beyond" is false.
    """

private let libraryRouteTask = """
    No meeting is open. Don't answer the question yet. Choose up to four short phrases to find relevant calls in the meeting library (names, meeting titles, projects or topics, one to three words each). Use the earlier conversation to resolve references in follow-up questions.
    Reply as JSON: {"beyond":true,"search":[...]}.
    """

/// The shape that comes back in. The model's server holds the reply to it.
let routeSchema = #"{"type":"object","properties":{"beyond":{"type":"boolean"},"search":{"type":"array","items":{"type":"string"}}},"required":["beyond","search"]}"#

struct AskRoute: Decodable, Equatable {
    var beyond: Bool
    var search: [String]
}

/**
 * The most that a search of the other meetings adds, in tokens, for a model that can be given
 * `window` tokens at once (largestContext): a tenth of the window, but never less than the 6,000
 * every window had before (so a window of 60,000 or less has what it had) or more than 10,000. The
 * model reads all of it before it writes a word, so the most is about what five meetings as long
 * as a 35-minute call's take whole, with eight transcript lines that match each: about 1,800 tokens
 * a meeting, going by AskTests' made-up ones. A brief shares out the same room between its meetings.
 */
func otherMeetingsTokens(_ window: Int) -> Int { min(10_000, max(6_000, window / 10)) }

/// How many meetings a search of the other meetings is spread over.
private let otherMeetingsCount = 5

/**
 * Answers from the open meeting and, when needed, other meetings. Without an open meeting, searches
 * the library. `scope` narrows the other meetings to one folder's, one category's or one person's, or to none: the
 * open meeting is read all the same. `history` is what has been asked and answered so far. `meetings` is the
 * app's own, so what it keeps for search is there for each question. With `meaning`, the other
 * meetings are found by the question's meaning as well as the search's words (otherMeetings), and
 * a first question from Home by its own words, without the model's search; nil, or while it can't
 * say, by the words alone. The Markdown answer links to the meetings it cites (see citationLinks).
 */
public func ask(_ config: Config, meeting rel: String?, question: String, history: [AskExchange] = [], meetings: Meetings? = nil,
                scope: AskScope = .everything, meaning: MeaningSearch? = nil, now: Date = Date(), locale: Locale = .autoupdatingCurrent,
                onStep: @escaping @Sendable (String) -> Void = { _ in }) async throws -> String {
    let meetings = meetings ?? Meetings(root: config.meetingsRoot)
    let files = try rel.map { try meetings.read($0) }
    let saved = meetings.tree().allMeetings.filter { $0.path != rel }
    if rel == nil, saved.isEmpty { return AskScope.everything.nothingToRead }
    // With a meeting open and nothing else in the scope, the question is answered from that meeting alone.
    let others = scope.narrowed(saved)
    if rel == nil, others.isEmpty { return scope.nothingToRead }
    let system = ChatMessage("system", askSystem(config))
    let think = config.llm.reasoning.ask
    // Last, after the meetings: the model keeps its reading of them for the next question.
    let tail = "\(historyBlock(history))Today is \(longDate(now)).\nQuestion: \(question)"
    let routing = rel == nil ? libraryRouteTask : routeTask
    let largest = largestContext(config.llm)
    let room = replyRoom(config.llm)
    let fixed = LocalModels.tokens(in: system.content + tail + routing) + room + 300
    let open = if let rel, let files {
        openMeetingText(config, rel, files, question: question, tokens: max(1_000, largest - fixed))
    } else { "" }
    let openTokens = LocalModels.tokens(in: open)
    // Room for what a search may add is asked for now, so the model isn't started again to fit it.
    let extra = others.isEmpty ? 0 : max(0, min(otherMeetingsTokens(largest), largest - fixed - openTokens))
    // And for people's notes, given after the meetings (givenNotes), while there are any to give.
    let peopleNotes = PeopleNotes(root: meetings.root)
    let notesRoom = askNotesRoom(peopleNotes, cap: peopleNotesTokens(largest), left: largest - fixed - openTokens - extra, heading: askNotesHeading(config))

    return try await withModel(config.llm, tokens: openTokens + fixed + extra + notesRoom, job: askJob(onStep)) { model, _ in
        onStep(rel == nil ? "Looking through your meetings" : "Reading this meeting")
        var found: [(path: String, text: String)] = []
        if extra >= 500 {
            let routePrompt = [open, tail, routing].filter { !$0.isEmpty }.joined(separator: "\n\n")
            // From Home the other meetings are always looked through, so how close each is to the
            // question is worked out while the model chooses what to search for. Beside a meeting,
            // only once it says the question reaches beyond it.
            let paths = others.map(\.path)
            async let early = rel == nil ? meaningScores(meaning, question, paths) : nil
            // A conversation's first question from Home is looked for by its own words and its meaning
            // alone (just below): on real questions the model's search phrases found no more, and
            // asking for them took seconds. A follow-up's own words often leave out what it's about,
            // so the model is asked for those; beside a meeting, its reply also says whether to look
            // beyond it.
            let firstFromHome = rel == nil && history.isEmpty ? await early != nil : false
            if !firstFromHome {
                do {
                    let reply = try await model.complete([system, ChatMessage("user", routePrompt)], schema: routeSchema, think: think, maxTokens: 4_096)
                    if let route = try? parseJsonObject(AskRoute.self, reply), rel == nil || route.beyond {
                        if rel != nil { onStep("Looking through your other meetings") }
                        let scores = rel == nil ? await early : await meaningScores(meaning, question, paths)
                        found = otherMeetings(meetings, others: others, besides: rel, phrases: route.search, tokens: extra, todos: config.todosEnabled, meaning: scores)
                    }
                } catch {
                    // With no open meeting there's nothing to fall back on if the search request fails. A
                    // reply cut off for room is like one that can't be read: the question's own words are searched.
                    if (rel == nil && !(error is ModelOutOfRoom)) || isCancellation(error) { throw error }
                }
            }
            if rel == nil, found.isEmpty {
                found = otherMeetings(meetings, others: others, besides: nil, phrases: questionWords(question), tokens: extra, todos: config.todosEnabled,
                                      meaning: await early, ownWords: firstFromHome)
            }
        }
        if rel == nil, found.isEmpty { return scope.nothingFound }
        onStep("Writing the answer")
        // The notes on the people in the meetings it reads, and on anyone the question names.
        let people = (files?.meta.participants ?? []) + found.flatMap { given in others.first { $0.path == given.path }?.participants ?? [] }
        let notes = givenNotes(peopleNotes, about: people, question: question, me: config.myName, heading: askNotesHeading(config), tokens: notesRoom)
        let prompt = ([open] + found.map(\.text) + [notes ?? "", tail]).filter { !$0.isEmpty }.joined(separator: "\n\n")
        let answer = try await model.complete([system, ChatMessage("user", prompt)], think: think, maxTokens: room)
        let sources = [rel].compactMap { $0 } + found.map(\.path)
        return citationLinks(theyThem(answer, names: files?.meta.participants ?? []), sources: sources, hasOpenMeeting: rel != nil, now: now, locale: locale)
    }
}

/// How close the meetings at `paths` are to a question, when search by meaning can say.
private func meaningScores(_ meaning: MeaningSearch?, _ question: String, _ paths: [String]) async -> MeaningScores? {
    await meaning?.scores(for: question, among: paths)
}

/// Whether an error is a request that was stopped on purpose.
public func isCancellation(_ error: Error) -> Bool {
    error is CancellationError || (error as? URLError)?.code == .cancelled
}

// MARK: - What the model is given

/// "Thu, Oct 29, 2026": a date the model can't misread.
func longDate(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "EEE, MMM d, yyyy"
    return formatter.string(from: date)
}

func heading(_ tag: Int, _ rel: String, _ meta: MeetingMeta, note: String = "") -> String {
    var lines = ["[M\(tag)] \(titleOfMeeting(rel, meta))\(parseISO(meta.startedAt).map { " · \(longDate($0))" } ?? "")\(note)"]
    if let people = meta.participants, !people.isEmpty { lines.append("Participants: \(people.joined(separator: ", "))") }
    return lines.joined(separator: "\n")
}

func section(_ title: String, _ body: String) -> String? {
    body.trimmed.isEmpty ? nil : "\(title):\n\(body.trimmed)"
}

/**
 * A section of an earlier meeting as the model is given it (see fitted): its title, and its lines,
 * each with its line break so they join back into the body, and with its turn for room when there
 * isn't room for all of the meeting, lowest first. Nil when there's nothing in it, as with section.
 */
struct GivenSection {
    let title: String
    let lines: [(text: String, turn: Int)]

    private init?(_ title: String, _ body: String, turn: (String) -> Int) {
        let lines = body.trimmed.components(separatedBy: "\n")
        guard lines != [""] else { return nil }
        self.title = title
        self.lines = lines.indices.map { i in (i < lines.count - 1 ? lines[i] + "\n" : lines[i], turn(lines[i])) }
    }

    /// Transcript lines: what was said about what was searched for, so they're given room first.
    static func transcript(_ title: String, _ body: String) -> GivenSection? { GivenSection(title, body) { _ in 0 } }

    /// A person's notes (givenNotes): one turn, so each person has an equal share.
    static func notes(_ title: String, _ body: String) -> GivenSection? { GivenSection(title, body) { _ in 0 } }

    /// To-dos: those still open are given room with the transcript lines. Those done come next,
    /// before the summary: a to-do is ticked after the call, so its summary can't say it's done.
    static func todos(_ title: String, _ body: String) -> GivenSection? {
        GivenSection(title, body) { parseTodos($0).first?.done == true ? 1 : 0 }
    }

    /// The summary: what's left.
    static func summary(_ body: String) -> GivenSection? { GivenSection("Summary", body) { _ in 2 } }

    /// Transcript lines that say one of a question's own words, which is less to go on than a phrase
    /// chosen to search for: they share what's left with the summary rather than going before it.
    static func wordLines(_ title: String, _ body: String) -> GivenSection? { GivenSection(title, body) { _ in 2 } }
}

/**
 * An earlier meeting as the model is given it, in `bytes` of UTF-8 at most: its `heading`, then its
 * sections, all of it as it is when it fits. When it doesn't, its lines are given room by their
 * turn (GivenSection), so the summary is what's cut first. The sections with lines in a turn
 * share what's left equally, what one doesn't need going to the others, and each takes its lines in
 * order until the next one doesn't fit, and has no more after that, in this turn or a later one: a
 * line is given whole or not at all, a section keeps its order, and one with nothing given is left
 * out. A heading that doesn't fit is cut at a whole character.
 */
func fitted(_ heading: String, _ sections: [GivenSection], bytes: Int) -> String {
    let text = { (given: GivenSection, kept: (Int) -> Bool) in
        section(given.title, given.lines.indices.filter(kept).map { given.lines[$0].text }.joined())
    }
    let whole = ([heading] + sections.compactMap { text($0) { _ in true } }).joined(separator: "\n\n")
    guard whole.utf8.count > bytes, heading.utf8.count <= bytes else { return whole.prefix(utf8: bytes) }
    var kept = sections.map { _ in Set<Int>() }
    // Sections with a line left out: nothing of theirs from a later turn goes in, or a to-do that's
    // done would be given where one still open wasn't.
    var stopped = Set<Int>()
    var left = bytes - heading.utf8.count
    for turn in Set(sections.flatMap { $0.lines.map(\.turn) }).sorted() {
        let lines = sections.indices.map { s in stopped.contains(s) ? [] : sections[s].lines.indices.filter { sections[s].lines[$0].turn == turn } }
        // A section's first line brings its title with it, and the blank line before that.
        let titles = sections.indices.map { kept[$0].isEmpty ? sections[$0].title.utf8.count + 4 : 0 }
        let wanted = sections.indices.map { s in lines[s].isEmpty ? 0 : lines[s].reduce(titles[s]) { $0 + sections[s].lines[$1].text.utf8.count } }
        for (s, share) in fairShares(wanted, of: left).enumerated() {
            var room = share
            for i in lines[s] {
                let size = sections[s].lines[i].text.utf8.count + (kept[s].isEmpty ? titles[s] : 0)
                guard size <= room else {
                    stopped.insert(s)
                    break
                }
                kept[s].insert(i)
                room -= size
                left -= size
            }
        }
    }
    return ([heading] + sections.indices.compactMap { s in text(sections[s], kept[s].contains) }).joined(separator: "\n\n")
}

/// `room` shared out between what several want: each has what it wants, up to an equal share of
/// what the others leave.
private func fairShares(_ wanted: [Int], of room: Int) -> [Int] {
    var shares = wanted.map { _ in 0 }, left = room
    for (n, i) in wanted.indices.sorted(by: { wanted[$0] < wanted[$1] }).enumerated() {
        shares[i] = min(wanted[i], left / (wanted.count - n))
        left -= shares[i]
    }
    return shares
}

/// The meeting that's open: everything in it, or as much of the transcript as there's room for.
private func openMeetingText(_ config: Config, _ rel: String, _ files: MeetingFiles, question: String, tokens: Int) -> String {
    let before = [
        heading(1, rel, files.meta, note: " (the meeting \(config.myName) has open)"),
        // Your notes are given below as notes, once.
        section("Summary", withoutYourNotes(forReading(files.summary))),
        config.todosEnabled ? section("To-dos ([x] = done)", files.todo) : nil,
        section("\(config.myName)'s own notes", files.notes),
    ].compactMap { $0 }.joined(separator: "\n\n")
    let (transcript, whole) = transcriptFor(files.transcript, question: question, tokens: max(500, tokens - LocalModels.tokens(in: before) - 50))
    let title = whole ? "Transcript ([mm:ss] is the time into the call)"
        : "Transcript ([mm:ss] is the time into the call; the call is too long to give whole, so these are the parts nearest the question)"
    return [before, section(title, transcript)].compactMap { $0 }.joined(separator: "\n\n")
}

private let commonWords: Set<String> = ["about", "anyone", "been", "call", "could", "does", "earlier", "everything", "from", "have", "meeting", "meetings",
                                        "said", "should", "that", "their", "them", "there", "they", "this", "today", "were", "what", "when", "where",
                                        "which", "will", "with", "would", "your"]

/// The words of a question that are worth looking for.
func questionWords(_ question: String) -> [String] {
    foldedForSearch(question).split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count >= 4 && !commonWords.contains($0) }
}

/**
 * A transcript as it's given to the model: whole when it fits in `tokens`. When it doesn't, the
 * paragraphs that share a word with the question, each with the one before and after it, in order;
 * or, when none do, its start. With `latest` (a call still going, where what was said last is what's
 * most often asked about), the latest of those paragraphs that there's room for, or its end.
 */
func transcriptFor(_ transcript: String, question: String, tokens: Int, latest: Bool = false) -> (text: String, whole: Bool) {
    if LocalModels.tokens(in: transcript) <= tokens { return (transcript.trimmed, true) }
    let paragraphs = transcript.components(separatedBy: "\n\n").filter { !$0.trimmed.isEmpty }
    let words = questionWords(question)
    var wanted = Set<Int>()
    for (i, paragraph) in paragraphs.enumerated() {
        let folded = foldedForSearch(paragraph)
        if words.contains(where: folded.contains) { wanted.formUnion([i - 1, i, i + 1]) }
    }
    var kept: [String] = []
    var used = 0
    for (i, paragraph) in (latest ? Array(paragraphs.enumerated().reversed()) : Array(paragraphs.enumerated())) where wanted.isEmpty || wanted.contains(i) {
        used += LocalModels.tokens(in: paragraph) + 1
        if used > tokens, !kept.isEmpty { break }
        kept.append(paragraph)
    }
    return ((latest ? kept.reversed() : kept).joined(separator: "\n\n"), false)
}

func historyBlock(_ history: [AskExchange]) -> String {
    guard !history.isEmpty else { return "" }
    let recent = history.suffix(4).map { turn -> String in
        // Without the links: the meetings they pointed to may not be in front of the model now.
        let answer = turn.answer.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        return "Question: \(turn.question)\nAnswer: \(answer.prefix(1_500))"
    }
    return "Earlier in this conversation:\n\(recent.joined(separator: "\n\n"))\n\n"
}

/**
 * The other meetings a question reaches for: those with one of the phrases in them (every word of
 * it, anywhere in the meeting), and the ones in the same folder as the open meeting, which is where
 * a series lives. The ones that match the phrases' words best come first (matchScores), with the
 * same folder's counting for 30% more, then those the search found, then the newest. With `meaning`
 * (how close each is to the question), every one of `others` can be read, words or not: they're
 * placed by words and meaning together (weightedScores), the same folder's still counting for 30%
 * more. Each is given as its summary, its to-dos
 * (unless `todos` is false: they're turned off) and the transcript lines that match, in an equal
 * share of `tokens` (fitted: the lines and to-dos first, the summary cut to what's left); one with
 * no line that matches, its transcript's piece nearest the question in meaning, when that's known.
 * With `ownWords`, the phrases are a question's own words, one each (a first question from Home),
 * and any one of them finds little on its own: the nearest piece is given whether or not a line
 * matches, a word counts only where it's said (not in the name a line starts with, or naming
 * someone on the call would find their every line), and the lines that match share the summary's
 * room rather than going before it.
 * The tags start at [M2] if a meeting is open and at [M1] otherwise.
 */
func otherMeetings(_ meetings: Meetings, others: [TreeNode], besides rel: String?, phrases: [String], tokens: Int, todos: Bool = true,
                   meaning: MeaningScores? = nil, ownWords: Bool = false) -> [(path: String, text: String)] {
    let phrases = phrases.map(\.trimmed).filter { !$0.isEmpty }.prefix(4)
    let folderOf = { (path: String) in (path as NSString).deletingLastPathComponent }
    let listed = others.map { (path: $0.path, label: "\(meetingTitle($0)) \(folderOf($0.path))") }
    var words: [String] = []
    for word in phrases.flatMap({ foldedForSearch($0).split(whereSeparator: \.isWhitespace).map(String.init) }) where !words.contains(word) {
        words.append(word)
    }
    let folder = rel.map(folderOf) ?? ""
    let inFolder = { (path: String) in !folder.isEmpty && folderOf(path) == folder }
    // Nothing to look for (no phrase, or filters alone) and no folder's meetings to give: nothing is
    // read. Unless how close they are in meaning is known: then there's always something.
    guard meaning != nil || phrases.contains(where: { !SearchQuery($0).terms.isEmpty }) || others.contains(where: { inFolder($0.path) }) else { return [] }
    // Every phrase is looked for, and the words counted, in one pass over the meetings.
    let (matched, counts) = meetings.matches(of: Array(phrases), counting: words, in: listed, todos: todos)
    let candidates = meaning != nil ? others : others.filter { matched[$0.path] != nil || inFolder($0.path) }
    guard !candidates.isEmpty else { return [] }
    // Scored against every meeting Ask may look through, so a word's rarity is the library's.
    var score = matchScores(counts)
    if let meaning { score = weightedScores(words: score, closeness: meaning.closeness, of: others.map(\.path)) }
    for node in candidates where inFolder(node.path) { score[node.path, default: 0] *= 1.3 }
    // On the same score, a meeting the search found comes before one that's only in the folder: a
    // word search finds inside another ("plan" in "explain") counts nothing here, so both can be 0.
    let order = { (node: TreeNode) in (score[node.path] ?? 0, matched[node.path] == nil ? 0 : 1, node.startedAt ?? .distantPast) }
    let ranked = candidates.sorted { order($0) > order($1) }.prefix(otherMeetingsCount)

    let each = tokens / ranked.count
    var found: [(path: String, text: String)] = []
    for node in ranked {
        guard let files = try? meetings.read(node.path) else { continue }
        let nearest = meaning?.nearestTurns[node.path].flatMap { meaningChunks(summary: "", transcript: files.transcript).dropFirst($0).first?.lines } ?? []
        let lines = files.transcript.components(separatedBy: "\n\n").filter { paragraph in
            // A line the nearest piece has isn't given twice.
            if ownWords, nearest.contains(paragraph.trimmed) { return false }
            let folded = foldedForSearch(ownWords ? saidIn(paragraph) : paragraph)
            return (matched[node.path] ?? []).contains { phrase in
                foldedForSearch(phrase).split(whereSeparator: \.isWhitespace).allSatisfy { folded.contains($0) }
            }
        }.prefix(8).map { $0.trimmed.prefix(utf8: 700) }
        let matchTitle = "Transcript lines that match the search ([mm:ss] is the time into that call)"
        let matching = ownWords ? GivenSection.wordLines(matchTitle, lines.joined(separator: "\n\n")) : .transcript(matchTitle, lines.joined(separator: "\n\n"))
        let transcript: [GivenSection?]
        if ownWords || lines.isEmpty, !nearest.isEmpty {
            // Found by its meaning rather than its words, or by words that say little each: the part
            // of the call nearest the question.
            transcript = [.transcript("Transcript lines nearest the question ([mm:ss] is the time into that call)",
                                      nearest.map { $0.prefix(utf8: 700) }.joined(separator: "\n\n")), matching]
        } else if rel == nil, lines.isEmpty {
            // A match on the title or participants alone can still have the answer in the transcript.
            // With ownWords no line says one of the words, so only the names lines start with could
            // choose the excerpt: it's the call's start instead.
            let excerpt = transcriptFor(files.transcript, question: ownWords ? "" : phrases.joined(separator: " "), tokens: min(600, each / 2))
            transcript = [.transcript("Transcript excerpt ([mm:ss] is the time into that call)", excerpt.text)]
        } else {
            transcript = [matching]
        }
        // As before summaries carried your notes: the other meetings' notes aren't given.
        let summary = GivenSection.summary(withoutYourNotes(forReading(files.summary)))
        let top = [heading(found.count + (rel == nil ? 1 : 2), node.path, files.meta), summary == nil ? "Summary: none was written." : nil]
        let sections: [GivenSection?] = [summary, todos ? .todos("To-dos ([x] = done)", files.todo) : nil] + transcript
        // Cut to its share of the room, which is counted in bytes.
        found.append((node.path, fitted(top.compactMap { $0 }.joined(separator: "\n\n"), sections.compactMap { $0 }, bytes: LocalModels.bytes(forTokens: each))))
    }
    return found
}

/// What's said in a paragraph of a transcript, without the time and the name each line starts with.
private func saidIn(_ paragraph: String) -> String {
    transcriptRows(paragraph).map { row in
        switch row {
        case .said(let line): line.text
        case .plain(let text): text
        }
    }.joined(separator: "\n")
}

/**
 * How well each meeting matches a search's words, by BM25: a word counts for more the fewer
 * meetings have it, each further time a meeting says it counts for less than the last, and a long
 * meeting needs to say it more often than a short one. `counts` has, for each meeting, how many
 * times it has each word and how long it is (Meetings.matches). Every meeting in it is scored,
 * those with none of the words as 0.
 */
func matchScores(_ counts: [String: (counts: [Int], length: Int)]) -> [String: Double] {
    guard !counts.isEmpty else { return [:] }
    let meetings = Double(counts.count)
    let averageLength = max(1, counts.values.reduce(0.0) { $0 + Double($1.length) } / meetings)
    let wordCount = counts.values.map(\.counts.count).max() ?? 0
    let rarity = (0..<wordCount).map { i in
        let having = Double(counts.values.filter { i < $0.counts.count && $0.counts[i] > 0 }.count)
        return log(1 + (meetings - having + 0.5) / (having + 0.5))
    }
    // BM25's usual settings: how soon saying a word again stops adding much, and how much length counts.
    let saturation = 1.2, lengthWeight = 0.75
    return counts.mapValues { meeting in
        let length = 1 - lengthWeight + lengthWeight * Double(meeting.length) / averageLength
        return zip(meeting.counts, rarity).reduce(0.0) { total, word in
            let times = Double(word.0)
            return total + word.1 * times * (saturation + 1) / (times + saturation * length)
        }
    }
}

// MARK: - Links in the answer

private let hrefCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~/")

/// A meeting folder's path as a link's target in an answer: percent-encoded.
func meetingHref(_ path: String) -> String { path.addingPercentEncoding(withAllowedCharacters: hrefCharacters) ?? path }

/**
 * The model cites a meeting by its tag: "[M2]", or "[M2 12:34]" for a line of its transcript. Here
 * each becomes a Markdown link the app opens: to the meeting (its target is the meeting folder's
 * path, percent-encoded), and with a time, to that moment in its transcript ("#12:34" on the end).
 * `sources` are the meetings' paths in tag order. If a meeting is open, it's first and its times
 * are shown as the time alone. A tag for a meeting that wasn't given is left as the model wrote it.
 */
func citationLinks(_ answer: String, sources: [String], hasOpenMeeting: Bool = true, now: Date = Date(),
                   locale: Locale = .autoupdatingCurrent) -> String {
    let time = try! NSRegularExpression(pattern: stampForm)
    let href = meetingHref
    func label(_ path: String) -> String {
        meetingLinkText(path, now: now, locale: locale) ?? ((path as NSString).lastPathComponent).replacingOccurrences(of: "]", with: "\\]")
    }
    func replacing(_ text: String, _ pattern: String, _ link: ([String?]) -> String?) -> String {
        let regex = try! NSRegularExpression(pattern: pattern)
        var out = text
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let replacement = link(groups(match, in: text)), let range = Range(match.range, in: out) else { continue }
            out.replaceSubrange(range, with: replacement)
        }
        return out
    }
    // "[M2]", "[M2 12:34]", "[M2, 12:34, 15:02]"; not one that's already a link's text.
    var out = replacing(answer, #"\[M(\d+)([^\]\[]*)\](?!\()"#) { g in
        guard let n = g[1].flatMap({ Int($0) }), n >= 1, n <= sources.count else { return nil }
        let path = sources[n - 1]
        let rest = g[2] ?? ""
        let times = time.matches(in: rest, range: NSRange(rest.startIndex..., in: rest)).compactMap { Range($0.range, in: rest).map { String(rest[$0]) } }
        if times.isEmpty { return "[\(label(path))](\(href(path)))" }
        return times.map { "[\(hasOpenMeeting && n == 1 ? $0 : "\(label(path)) · \($0)")](\(href(path))#\($0))" }.joined(separator: ", ")
    }
    // With only the open meeting in front of it, a bare "[12:34]" can only be a time in that one, and
    // so can each in "[12:34, 15:02]": they're linked, as a tag's are. Words with them ("[02:05,
    // notes]") say something (that it's a note), so they stay in their brackets, the times linked.
    if hasOpenMeeting, sources.count == 1 {
        out = replacing(out, "\\[((?:\(stampForm))[^\\]\\[]*)\\](?!\\()") { g in
            guard let inside = g[1] else { return nil }
            let whole = NSRange(inside.startIndex..., in: inside)
            let link = { (stamp: Substring) in "[\(stamp)](\(href(sources[0]))#\(stamp))" }
            let found = time.matches(in: inside, range: whole).compactMap { Range($0.range, in: inside) }
            let words = time.stringByReplacingMatches(in: inside, range: whole, withTemplate: "")
            if words.trimmingCharacters(in: CharacterSet(charactersIn: ",;").union(.whitespaces)).isEmpty {
                return found.map { link(inside[$0]) }.joined(separator: ", ")
            }
            var linked = "", from = inside.startIndex
            for range in found {
                linked += inside[from..<range.lowerBound] + link(inside[range])
                from = range.upperBound
            }
            return "\\[\(linked)\(inside[from...])\\]"
        }
    }
    return out
}
