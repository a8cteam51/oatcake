// Search by meaning (#181): Ask and the search field find meetings by what they're about, not only by
// the words in them. A small model (EmbeddingGemma 2, run by the same llama.cpp as the language
// model, in a server of its own) turns each piece of a meeting's summary and transcript into a list
// of numbers, and a question or search into another; the closer the two, the nearer in meaning. A
// meeting is as close as its closest piece. The numbers are kept in Oatcake's data folder
// (MeaningIndex), worked out from the Markdown and never written into the Meetings folder. Ask
// mixes closeness with how well a meeting matches the words (weightedScores): measured on a real
// library (docs/models.md), the meeting that answered a question was among the five read 44 times
// in 66, against 16 by the words alone. Until the model is on this Mac, everything works by words,
// as before.

import Accelerate
import CryptoKit
import Foundation

extension LocalModels {
    /// Search by meaning's model: Google DeepMind's EmbeddingGemma 2 (Apache-2.0), as llama.cpp's own
    /// GGUF conversion (ggml-org) at a fixed revision, checked against its SHA-256 like the language
    /// models. It comes with Oatcake's own language model, and is never one to choose: it writes
    /// nothing, it only measures. The figures llama.cpp's server needs of a model besides its file
    /// (memory, sampling, reasoning) are only there because it's started the same way: nothing reads
    /// them for this one.
    public static let embedding = LocalModel(
        id: "embeddinggemma-2", title: "EmbeddingGemma 2",
        detail: "By Google. Finds the meetings a question or search is about, whatever words they use.",
        file: "embeddinggemma-2-Q8_0.gguf",
        url: "https://huggingface.co/ggml-org/embeddinggemma-2-GGUF/resolve/6ea3e3a309d12a4779cfda98b8c19800d2d5da71/embeddinggemma-2-Q8_0.gguf",
        sha256: "2188ac1deca4b77dffefd603c2776a9d76d9d74ec01841392982ebb840b09135", bytes: 309_855_456,
        baseMemory: 0.5, memoryPerThousandTokens: 0, nativeContext: embeddingContext,
        thinking: unused, direct: unused, replyTokens: 0, legacy: false,
        reasoning: LlmConfig.Reasoning(summary: false, todos: false, names: false, ask: false, sharing: false))

    /// How many tokens one text may have. Each text is read whole in one step, so the server's step
    /// is this big too. A piece of a meeting is about 1,000 characters (meaningChunkSize): 250 to 400
    /// tokens in English, up to about 1,000 in a language written without spaces.
    static let embeddingContext = 2_048

    private static let unused = Sampling(temperature: 0, topP: 1, topK: 1, presencePenalty: 0)
}

// MARK: - Pieces of a meeting

/// About how many characters each piece of a meeting is.
let meaningChunkSize = 1_000

/**
 * A piece of a meeting as search by meaning reads it: part of its summary (whole sections, the
 * small ones together) or of its transcript (whole turns, the short ones together), without times
 * or bold. A turn or section longer than a piece is cut between sentences.
 */
struct MeaningChunk: Equatable, Sendable {
    let file: MeetingFile
    /// What's read.
    let text: String
    /// For a piece of the transcript, its turns as they're written, times and all: what Ask is given
    /// of the meeting when it was found by its meaning rather than its words.
    let lines: [String]
}

/// The time a transcript turn starts with: "**[12:34] Jane:** …".
let turnStamp = try! NSRegularExpression(pattern: "^\\**\\[(\(stampForm))\\]")

/// A transcript line's time, and the bold around it.
private let meaningStamp = try! NSRegularExpression(pattern: #"\*{0,2}\[\d{1,2}:\d{2}(?::\d{2})?\]\*{0,2}\s*"#)
private let sentenceEnd = try! NSRegularExpression(pattern: #"(?<=[.!?])\s+"#)
private let spacesAndTabs = try! NSRegularExpression(pattern: #"[ \t]+"#)

/// A turn or section as it's read: no times, no bold, one space between words.
private func readable(_ text: String) -> String {
    var text = meaningStamp.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
    text = text.replacingOccurrences(of: "**", with: "")
    return spacesAndTabs.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: " ").trimmed
}

/// A piece longer than `size`, cut between sentences (or, for one sentence that long, between words).
private func cutLong(_ text: String, _ size: Int) -> [String] {
    guard text.count > size else { return [text] }
    var parts: [String] = [], current = ""
    let range = NSRange(text.startIndex..., in: text)
    var sentences: [String] = [], from = text.startIndex
    for match in sentenceEnd.matches(in: text, range: range) {
        guard let gap = Range(match.range, in: text) else { continue }
        sentences.append(String(text[from..<gap.lowerBound]))
        from = gap.upperBound
    }
    sentences.append(String(text[from...]))
    for var sentence in sentences {
        while sentence.count > size {
            let first = String(sentence.prefix(size))
            let head = first.lastIndex(of: " ").map { String(first[..<$0]) }.flatMap { $0.isEmpty ? nil : $0 } ?? first
            if !current.isEmpty {
                parts.append(current)
                current = ""
            }
            parts.append(head)
            sentence = String(sentence.dropFirst(head.count)).trimmingCharacters(in: .whitespaces)
        }
        if !current.isEmpty, current.count + 1 + sentence.count > size {
            parts.append(current)
            current = sentence
        } else {
            current = (current + " " + sentence).trimmed
        }
    }
    if !current.isEmpty { parts.append(current) }
    return parts
}

/// Pieces joined in order into chunks of up to `size`, each with the indices of the pieces in it.
private func pack(_ pieces: [String], _ size: Int, joiner: String) -> [(text: String, from: [Int])] {
    var chunks: [(text: String, from: [Int])] = [], current = "", from: [Int] = []
    for (i, piece) in pieces.enumerated() {
        for part in cutLong(piece, size) {
            if !current.isEmpty, current.count + joiner.count + part.count > size {
                chunks.append((current, from))
                current = part
                from = [i]
            } else {
                current = current.isEmpty ? part : current + joiner + part
                if from.last != i { from.append(i) }
            }
        }
    }
    if !current.isEmpty { chunks.append((current, from)) }
    return chunks
}

/**
 * A meeting's pieces, its summary's first: the summary cut at its Markdown headings, without your
 * notes (they're private, and in notes.md) or the title block older files open with, and the
 * transcript cut between turns. Notes and to-dos aren't read.
 */
func meaningChunks(summary: String, transcript: String, size: Int = meaningChunkSize) -> [MeaningChunk] {
    var sections: [String] = [], current: [String] = []
    for line in withoutYourNotes(forReading(summary)).components(separatedBy: "\n") {
        if line.hasPrefix("#"), !current.isEmpty {
            sections.append(current.joined(separator: "\n"))
            current = []
        }
        current.append(line)
    }
    sections.append(current.joined(separator: "\n"))
    let summaryPieces = sections.map(readable).filter { !$0.isEmpty }
    let turns = transcript.components(separatedBy: "\n\n").filter { !readable($0).isEmpty }
    return pack(summaryPieces, size, joiner: "\n\n").map { MeaningChunk(file: .summary, text: $0.text, lines: []) }
        + pack(turns.map(readable), size, joiner: "\n").map { chunk in
            MeaningChunk(file: .transcript, text: chunk.text, lines: chunk.from.map { turns[$0].trimmed })
        }
}

/// A piece as the model is given it: with its meeting's title, as EmbeddingGemma's makers ask.
func meaningInput(title: String, _ chunk: MeaningChunk) -> String { "title: \(title) | text: \(chunk.text)" }

/// A question or search as the model is given it: as one looking for what answers it. (Asked as a
/// question for an answer instead, the measured hits were within a question of these.)
func meaningQuery(_ text: String) -> String { "task: search result | query: \(text)" }

/// What a piece's numbers are kept by: the text the model was given, so a piece that hasn't changed
/// isn't worked out again, wherever its meeting has moved to.
private func meaningKey(_ input: String) -> String {
    SHA256.hash(data: Data(input.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
}

// MARK: - The weighted mix

/// How much matching the words counts for, against closeness in meaning (the rest). 0.3 and 0.5
/// found the same number of answering meetings in #181's measurement; 0.3 is what was built.
let wordWeight = 0.3

/**
 * Each of `paths`' place in a ranking that mixes words and meaning: how well it matches the words
 * (`words`, BM25, as a share of the best match's) and how close it is in meaning (`closeness`, as a
 * share of the way from the least close of `paths` to the closest), `wordWeight` and the rest. A
 * meeting with none of the words is placed by its meaning alone, and one not yet looked at for its
 * meaning by its words alone. Scaled this way, a match on a rare word that a meeting also comes
 * close in meaning to stays first: in the measurement, every meeting found by its own words stayed
 * in the five Ask reads.
 */
func weightedScores(words: [String: Double], closeness: [String: Double], of paths: [String]) -> [String: Double] {
    let best = paths.compactMap { words[$0] }.max() ?? 0
    let close = paths.compactMap { closeness[$0] }
    let least = close.min() ?? 0, most = close.max() ?? 0
    var scores: [String: Double] = [:]
    for path in paths {
        let word = best > 0 ? (words[path] ?? 0) / best : 0
        // Not in the index yet (it's still being made, it waits for a call to end, or the meeting
        // couldn't be read): its words are all there is to go on, so they count in full.
        guard let near = closeness[path] else {
            scores[path] = word
            continue
        }
        let meaning = most > least ? (near - least) / (most - least) : 0
        scores[path] = wordWeight * word + (1 - wordWeight) * meaning
    }
    return scores
}

// MARK: - How close meetings are

/// Where in a meeting its closest piece is: which file, and which of that file's pieces.
public struct MeaningPlace: Equatable, Sendable {
    public let file: MeetingFile
    let index: Int
}

/// How close in meaning each meeting asked about is to a text (MeaningSearch.scores).
public struct MeaningScores: Sendable {
    /// Each meeting's closeness: its closest piece's (the cosine of the two, from -1 to 1).
    public var closeness: [String: Double] = [:]
    /// Where each meeting's closest piece is.
    public var nearest: [String: MeaningPlace] = [:]
    /// Each meeting's closest piece of its transcript, by its place among them, when it has one.
    var nearestTurns: [String: Int] = [:]
}

/**
 * The numbers worked out for every meeting's pieces, kept in a file in Oatcake's data folder and
 * brought up to date with the Meetings folder (update): a meeting whose summary, transcript or
 * meeting.json has changed since is read again, and only the pieces whose text is new are given to
 * the model. A meeting renamed or moved (in Oatcake or in Finder) keeps its pieces' numbers, unless
 * its title changed: the title is part of what each piece is read with. A meeting that has gone
 * takes its numbers with it.
 */
public actor MeaningIndex {
    /// Gives each of a list of texts its numbers. `someoneWaiting`: a question or a search, which
    /// goes before the work of bringing the index up to date.
    public typealias Embed = @Sendable (_ texts: [String], _ someoneWaiting: Bool) async throws -> [[Float]]

    private let file: URL
    /// What the numbers came from: they mean nothing to another model, so a file from another is thrown away.
    private let model: String
    private var loaded: Task<Void, Never>?
    private var meetings: [String: Entry] = [:]
    private var vectors: [String: [Float]] = [:]
    private var lastSaved = Date.distantPast
    private var unsaved = false

    /// A meeting as it was when its pieces were worked out: its files as the disk described them,
    /// and its pieces by their keys, the summary's then the transcript's.
    struct Entry: Codable, Equatable {
        var files: String
        var summary: [String]
        var transcript: [String]
    }

    public init(file: URL, model: String) {
        self.file = file
        self.model = model
    }

    /// How many meetings have their pieces worked out.
    public var count: Int {
        get async {
            await load()
            return meetings.count
        }
    }

    /**
     * Brings the index up to date with `nodes`, the Meetings folder's meetings now, newest first: each
     * that's new or changed is read and has its new pieces worked out (`embed`), and those that have
     * gone are left out. `progress` is told how many of those that needed it are done, of how many,
     * after each. Saved every quarter of a minute or so, and at the end, so an update that's stopped
     * (`stopped`, or its task cancelled) keeps what it did. A piece the model refuses is left without
     * numbers, and not sent again until its meeting changes (numbersOrRefused). Throws what `embed`
     * throws when the server itself isn't answering.
     */
    public func update(_ library: Meetings, meetings nodes: [TreeNode], embed: Embed,
                       progress: @Sendable (_ done: Int, _ of: Int) async -> Void = { _, _ in },
                       stopped: @Sendable () async -> Bool = { false }) async throws {
        await load()
        guard await leftOutGone(library, nodes) else { return }
        let root = library.root
        // Which have changed is told by their files alone, which is quick, before any is read.
        let paths = nodes.sorted { ($0.startedAt ?? .distantPast) > ($1.startedAt ?? .distantPast) }.map(\.path)
        let stamps = await offTaskThreads { paths.map { meaningFilesStamp(root, $0) } }
        let owed = zip(paths, stamps).filter { meetings[$0.0]?.files != $0.1 }
        var done = 0
        defer { saveIfDue(force: true) }
        for (path, stamp) in owed {
            if Task.isCancelled { throw CancellationError() }
            if await stopped() { return }
            // Read after its files were described, so a change made in between is seen next time.
            let read = await offTaskThreads { () -> (title: String, chunks: [MeaningChunk])? in
                // A summary or transcript that's there and can't be read (its permissions, or an
                // iCloud file that isn't downloaded) isn't taken for an empty one: the meeting is left
                // for a later update. Taken as read, it would stay so, as being let read needn't
                // change its stamp.
                guard let dir = try? resolveInside(root, path),
                      let summary = try? library.readIfThere(path, .summary),
                      let transcript = try? library.readIfThere(path, .transcript) else { return nil }
                let meta = fileInside(root, dir, "meeting.json").flatMap { tryJSON(MeetingMeta.self, $0) } ?? MeetingMeta()
                return (titleOfMeeting(path, meta), meaningChunks(summary: summary, transcript: transcript))
            }
            guard let read else { continue }
            let inputs = read.chunks.map { meaningInput(title: read.title, $0) }
            let keys = inputs.map(meaningKey)
            var missing: [(key: String, input: String)] = []
            for (key, input) in zip(keys, inputs) where vectors[key] == nil && !missing.contains(where: { $0.key == key }) {
                missing.append((key, input))
            }
            // A few at a time: a question waits for no more than one request's worth.
            for start in stride(from: 0, to: missing.count, by: 16) {
                if Task.isCancelled { throw CancellationError() }
                if await stopped() { return }
                let batch = Array(missing[start..<min(start + 16, missing.count)])
                let numbers = try await numbersOrRefused(batch.map(\.input), embed)
                for (each, vector) in zip(batch, numbers) { vectors[each.key] = vector.map(unitLength) }
            }
            // A refused piece keeps its place among the keys, without numbers, so each piece's place
            // still says which part of its file it is (MeaningPlace).
            let summaryCount = read.chunks.prefix { $0.file == .summary }.count
            meetings[path] = Entry(files: stamp, summary: Array(keys.prefix(summaryCount)), transcript: Array(keys.dropFirst(summaryCount)))
            unsaved = true
            done += 1
            await progress(done, owed.count)
            saveIfDue()
        }
        // Every meeting is up to date: numbers no meeting uses any more go. Looked for one by one,
        // not counted: a refused piece's key is used but has none.
        let used = Set(meetings.values.flatMap { $0.summary + $0.transcript })
        if vectors.keys.contains(where: { !used.contains($0) }) {
            vectors = vectors.filter { used.contains($0.key) }
            unsaved = true
        }
    }

    /**
     * Leaves out the meetings that have gone from `nodes`, as update does first, for while the model
     * isn't on this Mac to bring the rest up to date: what was read from a meeting moved to the Trash
     * doesn't wait for it. Their numbers stay until an update has been through every meeting, so
     * one moved meanwhile is found again with its own.
     */
    public func leaveOutGone(_ library: Meetings, meetings nodes: [TreeNode]) async {
        await load()
        guard await leftOutGone(library, nodes) else { return }
        saveIfDue(force: true)
    }

    /// The meetings that have gone from `nodes`, left out. False, with nothing left out, while the
    /// Meetings folder can't be listed; those under a folder inside it that can't be are kept.
    private func leftOutGone(_ library: Meetings, _ nodes: [TreeNode]) async -> Bool {
        // Read while it isn't there (on a drive that isn't plugged in) or can't be listed, the
        // Meetings folder has no meetings, but they haven't gone: left out, every one would be worked
        // out again when it's back.
        guard await offTaskThreads({ library.canBeListed }) else { return false }
        let here = Set(nodes.map(\.path))
        let missing = meetings.keys.filter { !here.contains($0) }
        // The same goes for a folder inside it, at any depth: what's under one that can't be listed stays.
        let kept = missing.isEmpty ? [] : await offTaskThreads { library.underFoldersThatCantBeListed(missing) }
        let gone = missing.filter { !kept.contains($0) }
        for path in gone { meetings.removeValue(forKey: path) }
        if !gone.isEmpty { unsaved = true }
        return true
    }

    /**
     * How close each of `paths` is to `query` (numbers from the same model): its closest piece's
     * cosine, and where that piece is. A meeting not in the index yet isn't in what comes back.
     */
    func scores(_ query: [Float], among paths: [String]) async -> MeaningScores {
        await load()
        let query = unitLength(query)
        var scores = MeaningScores()
        for path in paths {
            guard let entry = meetings[path] else { continue }
            var best = -Double.infinity, place: MeaningPlace?, bestTurn = -Double.infinity
            for (file, keys) in [(MeetingFile.summary, entry.summary), (.transcript, entry.transcript)] {
                for (i, key) in keys.enumerated() {
                    guard let vector = vectors[key], vector.count == query.count else { continue }
                    let cosine = Double(vDSP.dot(vector, query))
                    if cosine > best {
                        best = cosine
                        place = MeaningPlace(file: file, index: i)
                    }
                    if file == .transcript, cosine > bestTurn {
                        bestTurn = cosine
                        scores.nearestTurns[path] = i
                    }
                }
            }
            if let place {
                scores.closeness[path] = best
                scores.nearest[path] = place
            }
        }
        return scores
    }

    // MARK: Kept on the disk

    /// What the file starts with, and so which version of it this is.
    private static let magic = Data("OATCAKE MEANING 1\n".utf8)

    private struct Header: Codable {
        var model: String
        var dimensions: Int
        var meetings: [String: Entry]
        /// The numbers' keys, in the order the numbers follow the header.
        var keys: [String]
    }

    /// Reads what was kept, once: whatever asks while it's being read (a search just after launch)
    /// waits for that read, rather than finding the index empty. A file that can't be read, or is
    /// another model's, is as good as none: everything is worked out again.
    private func load() async {
        if loaded == nil { loaded = Task { await readKept() } }
        await loaded?.value
    }

    private func readKept() async {
        let file = file, model = model
        let kept = await offTaskThreads { () -> (meetings: [String: Entry], vectors: [String: [Float]])? in
            let data = orLog(.models, "Reading search by meaning's index", missingIsFine: true) { try Data(contentsOf: file, options: .mappedIfSafe) }
            guard let data else { return nil }
            return MeaningIndex.decode(data, model: model)
        }
        if let kept {
            meetings = kept.meetings
            vectors = kept.vectors
        }
    }

    static func decode(_ data: Data, model: String) -> (meetings: [String: Entry], vectors: [String: [Float]])? {
        guard data.count > magic.count + 4, data.prefix(magic.count) == magic else { return nil }
        var offset = data.startIndex + magic.count
        let length = data[offset..<offset + 4].withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self))) }
        offset += 4
        guard length > 0, offset + length <= data.endIndex,
              let header = try? JSONDecoder().decode(Header.self, from: data[offset..<offset + length]),
              header.model == model, header.dimensions > 0 else { return nil }
        offset += length
        let size = header.dimensions * MemoryLayout<Float>.size
        guard data.endIndex - offset == header.keys.count * size else { return nil }
        var vectors: [String: [Float]] = [:]
        vectors.reserveCapacity(header.keys.count)
        // Copied as they were written: Oatcake runs only on Apple silicon, which keeps a number's
        // bytes the same way round wherever it's read.
        for (n, key) in header.keys.enumerated() {
            let start = offset + n * size
            vectors[key] = [Float](unsafeUninitializedCapacity: header.dimensions) { buffer, count in
                count = data.copyBytes(to: buffer, from: start..<start + size) / MemoryLayout<Float>.size
            }
        }
        return (header.meetings, vectors)
    }

    static func encode(meetings: [String: Entry], vectors: [String: [Float]], model: String) -> Data? {
        let keys = vectors.keys.sorted()
        let dimensions = vectors.values.first?.count ?? 0
        guard keys.allSatisfy({ vectors[$0]?.count == dimensions }),
              let header = try? JSONEncoder().encode(Header(model: model, dimensions: max(1, dimensions), meetings: meetings, keys: keys)) else { return nil }
        var data = magic
        withUnsafeBytes(of: UInt32(header.count).littleEndian) { data.append(contentsOf: $0) }
        data.append(header)
        data.reserveCapacity(data.count + keys.count * dimensions * 4)
        for key in keys { vectors[key]!.withUnsafeBytes { data.append(contentsOf: $0) } }
        return data
    }

    /// Writes what has changed, every quarter of a minute at most while an update goes on, and when
    /// it ends (`force`). Written whole, to a new file renamed into place, so a crash part-way leaves
    /// the one before.
    private func saveIfDue(force: Bool = false) {
        guard unsaved, force || Date().timeIntervalSince(lastSaved) >= 15 else { return }
        guard let data = Self.encode(meetings: meetings, vectors: vectors, model: model) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Only this account can read it, from the moment it's made: it's worked out from what was
        // said on your calls.
        guard orLog(.models, "Saving search by meaning's index", once: true, { try writeAtomic(file, data, permissions: 0o600) }) != nil else { return }
        unsaved = false
        lastSaved = Date()
    }
}

/// A meeting's summary, transcript and meeting.json as the disk describes them (FileStamp): when
/// none has changed, neither have its pieces.
func meaningFilesStamp(_ root: URL, _ path: String) -> String {
    guard let dir = try? resolveInside(root, path) else { return "" }
    return [MeetingFile.summary.rawValue, MeetingFile.transcript.rawValue, "meeting.json"].map { name in
        guard let file = fileInside(root, dir, name), let stamp = FileStamp(file) else { return "-" }
        return "\(stamp.size).\(stamp.seconds).\(stamp.nanoseconds).\(stamp.inode).\(stamp.mode)"
    }.joined(separator: " ")
}

/// A short text any server that's answering gives numbers for: asked after a text that failed, it
/// tells one the model refuses from a server that has stopped or isn't answering.
private let meaningProbe = meaningQuery("a meeting")

/**
 * `texts`' numbers, nil for each the model refuses (llama.cpp fails a whole request with one text
 * too long for it), so the rest of an update goes on without it. A request that fails is asked again
 * a text at a time to find which. A text is only taken as refused while the server still answers a
 * short one after it: when that fails too, the server itself is failing, and that's thrown, so the
 * update stops and is tried again later with nothing taken as refused.
 */
private func numbersOrRefused(_ texts: [String], _ embed: MeaningIndex.Embed) async throws -> [[Float]?] {
    do {
        return try await numbersFor(texts, embed)
    } catch let error where !isCancellation(error) {
        _ = try await numbersFor([meaningProbe], embed)
        guard texts.count > 1 else { return [nil] }
        var numbers: [[Float]?] = []
        for text in texts {
            do {
                numbers.append(try await numbersFor([text], embed)[0])
            } catch let error where !isCancellation(error) {
                numbers.append(nil)
            }
        }
        // Still answering after them: those that failed were refused, not lost to the server stopping part-way.
        if numbers.contains(where: { $0 == nil }) { _ = try await numbersFor([meaningProbe], embed) }
        return numbers
    }
}

/// `embed`'s numbers for `texts`, a list for each.
private func numbersFor(_ texts: [String], _ embed: MeaningIndex.Embed) async throws -> [[Float]] {
    let numbers = try await embed(texts, false)
    guard numbers.count == texts.count else { throw OatcakeError("The model for search by meaning gave the wrong number of answers.") }
    return numbers
}

private func unitLength(_ vector: [Float]) -> [Float] {
    let length = (vDSP.sumOfSquares(vector)).squareRoot()
    return length > 0 ? vDSP.divide(vector, length) : vector
}

// MARK: - Searching

/**
 * Search by meaning as Ask and the search field use it: the index, the model that works out a text's
 * numbers, and whether that model is on this Mac. Takes any text and any meetings, so it isn't tied
 * to how Ask or search ask. While the model isn't there, or no meeting has been looked at yet, it
 * finds nothing, and they work by words as they did before it.
 */
public final class MeaningSearch: Sendable {
    public static let shared = MeaningSearch(index: MeaningIndex(file: Paths.meaningIndex, model: LocalModels.embedding.sha256),
                                             embed: serverEmbedding(.embedding),
                                             available: { await LocalModels.isReady(LocalModels.embedding) })

    public let index: MeaningIndex
    let embed: MeaningIndex.Embed
    let available: @Sendable () async -> Bool

    init(index: MeaningIndex, embed: @escaping MeaningIndex.Embed, available: @escaping @Sendable () async -> Bool) {
        self.index = index
        self.embed = embed
        self.available = available
    }

    /// Whether the model is on this Mac, so the index can be brought up to date.
    public var isAvailable: Bool { get async { await available() } }

    /// Brings the index up to date with the Meetings folder (MeaningIndex.update).
    public func update(_ library: Meetings, meetings: [TreeNode], progress: @escaping @Sendable (Int, Int) async -> Void = { _, _ in },
                       stopped: @escaping @Sendable () async -> Bool = { false }) async throws {
        try await index.update(library, meetings: meetings, embed: embed, progress: progress, stopped: stopped)
    }

    /**
     * How close each of `paths` is in meaning to `text`, a question or the words of a search. Nil when
     * it can't say: the model isn't here, no meeting has been looked at yet, or the model couldn't be
     * asked. Whatever asks goes on by words then, as it would have without this.
     */
    public func scores(for text: String, among paths: [String]) async -> MeaningScores? {
        guard !text.trimmed.isEmpty, !paths.isEmpty, await available(), await index.count > 0 else { return nil }
        let query: [Float]?
        do { query = try await embed([meaningQuery(text)], true).first } catch {
            logFailure(.models, "Searching by meaning", error, once: true)
            return nil
        }
        guard let query else { return nil }
        let scores = await index.scores(query, among: paths)
        return scores.closeness.isEmpty ? nil : scores
    }
}

/**
 * Works out texts' numbers with Oatcake's own server for the model (`server`), started when it's
 * first needed and stopped after a while with nothing to do, like the language model's. It works
 * on one request at a time, and a question or a search goes before the index's next one.
 */
public func serverEmbedding(_ server: ModelServer, model: LocalModel = LocalModels.embedding) -> MeaningIndex.Embed {
    { texts, someoneWaiting in
        let chat = try await server.lease(model, context: LocalModels.embeddingContext, job: ModelJob(first: someoneWaiting))
        do {
            let numbers = try await chat.embed(texts)
            await server.release()
            return numbers
        } catch {
            await server.release()
            throw error
        }
    }
}

/**
 * The line search shows for a meeting found by its meaning: the start of its closest piece, from
 * the file it's in, with the time of the transcript turn it starts with. Nil when the meeting has
 * changed since and that piece isn't there.
 */
public func meaningHit(_ meetings: Meetings, path: String, at place: MeaningPlace) -> SearchHit? {
    guard let files = try? meetings.read(path) else { return nil }
    let chunks = meaningChunks(summary: files.summary, transcript: files.transcript).filter { $0.file == place.file }
    guard chunks.indices.contains(place.index) else { return nil }
    let chunk = chunks[place.index]
    // A section's first line that says something, not its heading.
    let lines = chunk.text.components(separatedBy: "\n").map(plainLine).filter { !$0.isEmpty }
    let line = chunk.text.components(separatedBy: "\n").first { !$0.trimmed.isEmpty && !$0.hasPrefix("#") }.map(plainLine) ?? lines.first ?? ""
    let stamp = chunk.lines.first.flatMap { firstMatch(turnStamp, $0)?[1] ?? nil }
    return SearchHit(path: path, file: place.file, line: line, stamp: stamp)
}

/**
 * What the search field adds under the meetings its words found: up to `limit` of the others that
 * are closest in meaning, closest first, each at least `floor` close (cosine). Fewer, or none, when
 * nothing else is close: the words have already found what has them.
 */
public func closeInMeaning(_ scores: MeaningScores, besides found: Set<String>, limit: Int = 5, floor: Double = meaningSearchFloor) -> [String] {
    scores.closeness.filter { !found.contains($0.key) && $0.value >= floor }
        .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
        .prefix(limit).map(\.key)
}

/**
 * How close a meeting has to be for the search field to offer it. This model's cosines between a
 * search and a meeting's pieces sit between about 0.6 and 0.8 whatever the words, so the floor is
 * high: on a real library of 153 meetings, 15 searches for things no meeting was about came no
 * closer than 0.65, and the search phrases Ask's model chose for 22 questions found something at
 * 0.68 or closer 103 times in 117 (docs/models.md).
 */
public let meaningSearchFloor = 0.68
