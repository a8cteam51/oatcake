// Related meetings during a call (#381): while a call is recorded with the live transcript on, an
// earlier meeting is shown at the top of the notes when what's just been said matches it, by its
// words and by its meaning. The rule and its numbers were measured on a real library: see
// docs/models.md.

import Foundation

/// How related meetings are looked for during a call.
public enum RelatedMeetings {
    /// Seconds between looks.
    public static let tick = 10
    /// Seconds of the call a look reads: what was said in the last minute.
    public static let window: Double = 60
    /// Seconds after a card before another can come.
    public static let spacing: Double = 120
    /// Cards shown at once: a third takes the place of the oldest.
    public static let most = 2
    /// The most of the window a look reads: its newest characters. A minute of quick talk is about
    /// 1,000; more than this is a transcript catching up after a while behind, and the newest of it
    /// is what's being talked about.
    public static let characters = 1_500
}

/**
 * How close in meaning (cosine) the meeting the words match best has to be for a card. Higher than
 * search's (meaningSearchFloor): a card comes without being asked for, so it has to be right more
 * often. On a real library, replaying 37 calls, about four cards in five at this floor were judged
 * relevant, at about two an hour (docs/models.md).
 */
public let relatedMeetingsFloor = 0.803

/// What was said in the last minute of the call (a line counts while any of it is in that minute),
/// in order and without names: its newest `RelatedMeetings.characters`, cut between words.
public func relatedWindow(_ lines: [LiveTranscriptLine], at now: Double) -> String {
    let said = lines.filter { $0.end > now - RelatedMeetings.window }.sorted { $0.start < $1.start }
        .map(\.text.trimmed).filter { !$0.isEmpty }.joined(separator: " ")
    guard said.count > RelatedMeetings.characters else { return said }
    let cut = said.index(said.endIndex, offsetBy: -RelatedMeetings.characters)
    var kept = said[cut...]
    // A word cut in two isn't one.
    if !said[said.index(before: cut)].isWhitespace, let space = kept.firstIndex(where: \.isWhitespace) { kept = kept[space...] }
    return String(kept).trimmed
}

/// The part of a related meeting a card shows: its piece closest in meaning to what was said.
public struct RelatedPassage: Equatable, Sendable {
    public let file: MeetingFile
    /// The summary section's heading (the first, when the piece has several).
    public let heading: String?
    /// The time the first transcript turn starts at ("03:10").
    public let stamp: String?
    /// One line to each bullet point or turn, without Markdown: "Jane Doe: The venue is booked."
    public let text: String
}

/// An earlier meeting shown during a call.
public struct RelatedCard: Equatable, Sendable, Identifiable {
    public var id: String { path }
    public internal(set) var path: String
    public internal(set) var title: String
    /// Seconds into the call it was shown at.
    public let at: Double
    public let closeness: Double
    public var passage: RelatedPassage?
    /// The words said that the meeting has: it opens with them marked.
    public var words: [String] = []
}

/**
 * A call's cards, newest first, and what decides when the next look is made. A meeting is offered
 * once a call: shown, dismissed or replaced, it doesn't come back.
 */
public struct RelatedCards: Equatable, Sendable {
    public private(set) var shown: [RelatedCard] = []
    /// Every meeting shown this call, in order.
    public private(set) var offered: [String] = []
    private var lastCardAt: Double?
    private var lastWindow = ""

    public init() {}

    /// Whether to look at `window` now: not while the call is paused, within two minutes of the last
    /// card, when nothing has been said in the last minute, or when nothing new has been since the
    /// last look.
    public mutating func shouldLook(_ window: String, at now: Double, paused: Bool) -> Bool {
        guard !paused, !window.isEmpty, window != lastWindow else { return false }
        if let lastCardAt, now - lastCardAt < RelatedMeetings.spacing { return false }
        lastWindow = window
        return true
    }

    public mutating func show(_ card: RelatedCard) {
        guard !offered.contains(card.path) else { return }
        offered.append(card.path)
        lastCardAt = card.at
        shown = Array(([card] + shown).prefix(RelatedMeetings.most))
    }

    public mutating func dismiss(_ path: String) {
        shown.removeAll { $0.path == path }
    }

    /// A folder or meeting has been renamed or moved (`remap`): the cards open their meetings where they
    /// are now, and one already offered isn't offered again there.
    public mutating func moved(_ remap: (String) -> String) {
        for i in shown.indices { shown[i].path = remap(shown[i].path) }
        offered = offered.map(remap)
    }

    /// The Meetings folder has been read again: a card has its meeting's title as it is in `tree`, and
    /// goes if its meeting was in the tree before (`previous`) and isn't in this one. One in neither
    /// has just been renamed, and the read that has it is on its way.
    public mutating func follow(_ tree: TreeNode, previous: TreeNode?) {
        shown.removeAll { tree.find($0.path) == nil && previous?.find($0.path) != nil }
        for i in shown.indices {
            if let node = tree.find(shown[i].path) { shown[i].title = meetingTitle(node) }
        }
    }
}

/// The meetings a call's cards leave out: those its brief was written from, which are on the screen
/// already, the meeting it carries on, wherever that is now, and any saved from the call's own
/// `recording` (none is while it's recorded: it's saved once it has been transcribed).
public func relatedLeftOut(briefSources: [String], carriesOn: CarryOn?, recording: String, among nodes: [TreeNode]) -> Set<String> {
    var out = Set(briefSources)
    out.formUnion(nodes.filter { $0.recording == recording }.map(\.path))
    if let carriesOn {
        out.insert(carriesOn.meeting)
        out.formUnion(nodes.filter { $0.recording == carriesOn.recording }.map(\.path))
    }
    return out
}

/// The meeting `scores` (matchScores) rank first, of those not left out; ties go to the first path.
/// None when no meeting has any of the words.
func relatedByWords(_ scores: [String: Double], excluding: Set<String>) -> String? {
    scores.filter { $0.value > 0 && !excluding.contains($0.key) }
        .max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key
}

/// The passage of a meeting at `place` (MeaningScores.nearest). Short summary sections are read
/// together, as one piece: of those, the section with most of `words` (the words said), its heading
/// included, or the first. Nil when the meeting has changed since and that piece isn't there. Reads
/// the meeting's files: not on Swift's task threads.
func relatedPassage(_ meetings: Meetings, path: String, at place: MeaningPlace, words: [String] = []) -> RelatedPassage? {
    guard let files = try? meetings.read(path) else { return nil }
    let chunks = meaningChunks(summary: files.summary, transcript: files.transcript).filter { $0.file == place.file }
    guard chunks.indices.contains(place.index) else { return nil }
    let chunk = chunks[place.index]
    let lines = chunk.text.components(separatedBy: "\n")
    var heading = place.file == .summary ? lines.first { $0.hasPrefix("#") }.map(plainLine) : nil
    var text = lines.filter { !$0.hasPrefix("#") }.map(plainLine).filter { !$0.isEmpty }
    // A section's points one to a line, as the summary has them: what's read for its meaning runs
    // them together where one ended with a time.
    if heading != nil {
        let summary = withoutYourNotes(forReading(files.summary)).components(separatedBy: "\n")
        // A heading can come more than once (a call carried on, say): each of this piece's is the one
        // of its name that comes after as many as the pieces before it have. Each heading is in one piece.
        var seen: [String: Int] = [:]
        for earlier in chunks[..<place.index] {
            for name in earlier.text.components(separatedBy: "\n").filter({ $0.hasPrefix("#") }).map(plainLine) { seen[name, default: 0] += 1 }
        }
        let sections: [(heading: String, text: [String])] = lines.filter { $0.hasPrefix("#") }.map(plainLine).compactMap { name in
            let starts = summary.indices.filter { summary[$0].hasPrefix("#") && plainLine(summary[$0]) == name }
            let nth = seen[name, default: 0]
            seen[name] = nth + 1
            return (starts.indices.contains(nth) ? starts[nth] : starts.first).map { at in
                (name, summary[(at + 1)...].prefix { !$0.hasPrefix("#") }.map(plainLine).filter { !$0.isEmpty })
            }
        }
        if let best = sections.max(by: { relatedWordsIn([$0.heading] + $0.text, of: words).count < relatedWordsIn([$1.heading] + $1.text, of: words).count }) {
            (heading, text) = (best.heading, best.text)
        }
    }
    let stamp = chunk.lines.first.flatMap { firstMatch(turnStamp, $0)?[1] ?? nil }
    return RelatedPassage(file: place.file, heading: heading, stamp: stamp, text: text.joined(separator: "\n"))
}

/// Which of `words` (folded, as questionWords gives them) start a word in `lines`, in their order.
func relatedWordsIn(_ lines: [String], of words: [String]) -> [String] {
    let text = foldedForSearch(lines.joined(separator: "\n"))
    return words.filter { wordStarts($0, in: text) > 0 }
}

/// The words said that a card's meeting opens with marked in Find: those its summary section has,
/// or those the transcript turn it opens at has (Find steps through the lines that have them all,
/// so that turn is one). All the words said that the meeting has, without a passage.
func relatedMarks(_ passage: RelatedPassage?, of words: [String]) -> [String] {
    guard let passage else { return words }
    let shown = passage.file == .transcript ? [passage.text.components(separatedBy: "\n").first ?? ""] : [passage.heading ?? "", passage.text]
    return relatedWordsIn(shown, of: words)
}

/**
 * How many times each of a look's words starts a word in each meeting, and how long it is: what
 * Meetings.matches counts for ranking them, from each meeting's files read once a call rather than
 * scanned at every look (WordStarts). A meeting is read again only when one of its files has changed
 * (FileStamp); otherwise a look costs a check of its files and a binary search for each word. A word
 * that isn't ASCII letters and digits alone is still counted by Meetings.matches. One for each
 * call's looks (RelatedLookout), gone when they end.
 */
public final class RelatedWordCounts: @unchecked Sendable {
    private struct Read {
        let stamps: [FileStamp?]
        let starts: WordStarts
        let length: Int
    }
    private let lock = NSLock()
    private var kept: [String: Read] = [:]
    /// How many times a meeting's files have been read.
    private(set) var reads = 0

    public init() {}

    /// As `meetings.matches(of: [], counting: words, in: listed, todos: todos).counts`. Reads files: off
    /// Swift's task threads. When `todos` changes, each meeting is read again: its stamps are of other files.
    func counts(of words: [String], in meetings: Meetings, _ listed: [(path: String, label: String)], todos: Bool = true) -> [String: (counts: [Int], length: Int)] {
        let folded = words.map(foldedForSearch), keys = folded.map(WordStarts.Word.init)
        // The files matches counts in.
        let order: [MeetingFile] = todos ? [.summary, .todo, .notes, .transcript] : [.summary, .notes, .transcript]
        let root = meetings.root
        return lock.withLock {
            var counts: [String: (counts: [Int], length: Int)] = [:]
            var keep: [String: Read] = [:]
            for meeting in listed {
                guard let dir = try? resolveInside(root, meeting.path) else { continue }
                let files = order.map { fileInside(root, dir, $0.rawValue) }
                let stamps = files.map { $0.flatMap { FileStamp($0) } }
                let read: Read
                if let was = kept[meeting.path], was.stamps == stamps {
                    read = was
                    keep[meeting.path] = read
                } else {
                    // As search keeps a file: not when it couldn't be read, so it's tried again next time.
                    var unread = false
                    let texts = zip(files, stamps).map { file, stamp in
                        guard let file, stamp != nil else { return "" }
                        guard let text = try? readTextIfThere(file) else { unread = true; return "" }
                        return foldedForSearch(text)
                    }
                    read = Read(stamps: stamps, starts: WordStarts(texts), length: texts.reduce(0) { $0 + $1.utf8.count })
                    reads += 1
                    if !unread { keep[meeting.path] = read }
                }
                let label = foldedForSearch(meeting.label)
                counts[meeting.path] = (zip(folded, keys).map { word, key in key.map { read.starts.count($0) + wordStarts(word, in: label) } ?? 0 }, read.length)
            }
            kept = keep
            let others = keys.indices.filter { keys[$0] == nil }
            guard !others.isEmpty else { return counts }
            let more = meetings.matches(of: [], counting: others.map { words[$0] }, in: listed, todos: todos).counts
            for path in Array(counts.keys) {
                guard let found = more[path] else { counts[path] = nil; continue }
                for (at, word) in others.enumerated() { counts[path]?.counts[word] = found.counts[at] }
            }
            return counts
        }
    }
}

/**
 * Finds the meeting for a card (rule F): the one the window's words match best, by Ask's BM25
 * (matchScores, over every meeting, so a word's rarity is the library's), if it's close enough in
 * meaning as well (relatedMeetingsFloor). Words alone find meetings that share a name with what's
 * said and nothing else; meaning alone finds meetings on the same sort of subject. A meeting the
 * index hasn't read yet can't be close enough. The model is asked only once the words have found one.
 */
public struct RelatedFinder: Sendable {
    public typealias Embed = @Sendable (_ texts: [String]) async throws -> [[Float]]
    let meetings: Meetings
    let index: MeaningIndex
    let counted: RelatedWordCounts
    let todos: Bool
    let embed: Embed

    /// `counted`: the call's (RelatedLookout's), kept from one look to the next. `todos`: whether the
    /// words in a meeting's to-dos count (Collect to-dos is on).
    public init(meetings: Meetings, index: MeaningIndex, counted: RelatedWordCounts, todos: Bool, embed: @escaping Embed) {
        self.meetings = meetings
        self.index = index
        self.counted = counted
        self.todos = todos
        self.embed = embed
    }

    /// The card for `window`, said `at` seconds into the call, from `nodes`, leaving out `excluding`.
    public func find(_ window: String, among nodes: [TreeNode], excluding: Set<String>, at time: Double) async throws -> RelatedCard? {
        let words = questionWords(window).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        guard !words.isEmpty, !nodes.isEmpty else { return nil }
        let listed = nodes.map { (path: $0.path, label: "\(meetingTitle($0)) \(($0.path as NSString).deletingLastPathComponent)") }
        let (meetings, counted, todos) = (meetings, counted, todos)
        let counts = await offTaskThreads { counted.counts(of: words, in: meetings, listed, todos: todos) }
        guard let pick = relatedByWords(matchScores(counts), excluding: excluding),
              let node = nodes.first(where: { $0.path == pick }),
              let query = try await embed([meaningQuery(window)]).first else { return nil }
        let scores = await index.scores(query, among: [pick])
        guard let closeness = scores.closeness[pick], closeness >= relatedMeetingsFloor else { return nil }
        let place = scores.nearest[pick]
        let has = zip(words, counts[pick]?.counts ?? []).filter { $0.1 > 0 }.map(\.0)
        let passage = await offTaskThreads { place.flatMap { relatedPassage(meetings, path: pick, at: $0, words: has) } }
        return RelatedCard(path: pick, title: meetingTitle(node), at: time, closeness: closeness, passage: passage,
                           words: relatedMarks(passage, of: has))
    }
}

/**
 * The looks of one call, every `RelatedMeetings.tick` seconds, and search by meaning's server for
 * them. The server is taken the first time a look needs the model and held until the call's cards
 * end, so it isn't stopped for having nothing to do between looks (ModelServer.stopIfIdle), nor
 * started again for each. A server that fails is let go of and taken again at the next look; after
 * three failures in a row the call goes on without cards. The words in each meeting are counted for
 * them too (`counted`), and go with the lookout when the call's cards end.
 */
public actor RelatedLookout {
    public nonisolated let counted = RelatedWordCounts()
    private let server: ModelServer
    private let model: LocalModel
    private let every: Duration
    private var ticking: Task<Void, Never>?
    private var chat: LocalChat?
    private var ended = false
    private var failures = 0

    public init(server: ModelServer = .embedding, model: LocalModel = LocalModels.embedding, every: Duration = .seconds(RelatedMeetings.tick)) {
        self.server = server
        self.model = model
        self.every = every
    }

    /// Looks every tick, one look at a time, until `end`.
    public func start(_ look: @escaping @Sendable () async -> Void) {
        guard !ended, ticking == nil else { return }
        let every = every
        ticking = Task {
            while true {
                do { try await Task.sleep(for: every) } catch { return }
                guard !Task.isCancelled else { return }
                await look()
            }
        }
    }

    /// Each text's numbers, from the server held for the call.
    public func embed(_ texts: [String]) async throws -> [[Float]] {
        guard !ended else { throw CancellationError() }
        guard failures < 3 else { throw OatcakeError("Search by meaning’s model couldn’t be asked.") }
        do {
            if chat == nil {
                let leased = try await server.lease(model, context: LocalModels.embeddingContext, job: ModelJob(doing: "looking for related meetings"))
                // The call's cards ended while it was on its way.
                guard !ended else {
                    await server.release()
                    throw CancellationError()
                }
                chat = leased
            }
            guard let chat else { throw CancellationError() }
            let numbers = try await chat.embed(texts)
            failures = 0
            return numbers
        } catch {
            if chat != nil {
                chat = nil
                await server.release()
            }
            if !isCancellation(error) { failures += 1 }
            throw error
        }
    }

    /// No more looks, and the server is let go of. A look under way is finished first (the server
    /// is refused it now), so none runs once this returns.
    public func end() async {
        ended = true
        let ticks = ticking
        ticking = nil
        ticks?.cancel()
        await ticks?.value
        if chat != nil {
            chat = nil
            await server.release()
        }
    }
}

/**
 * What becomes of search by meaning's server during a call, every half minute (MeaningIndexing).
 * With related meetings on, it's theirs: kept while they hold it, and stopped only after ten
 * minutes with nothing to do, as at any other time. Without them it's stopped, as nothing else
 * uses it during a call, and it would take memory from the recording.
 */
public func serverDuringCall(_ server: ModelServer = .embedding, cards: Bool) async {
    if cards { await server.stopIfIdle(for: 600) } else { await server.stop() }
}
