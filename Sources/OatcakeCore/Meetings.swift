// The Meetings folder on disk is the source of truth: a folder holding meeting.json is a meeting,
// any other folder is a folder you organise meetings into. Renames and moves here are plain
// filesystem renames, so Finder and the app stay in step.

import Foundation

public struct TreeNode: Identifiable, Equatable, Hashable, Sendable {
    public enum Kind: Sendable { case folder, meeting }
    public var name: String
    /// Path relative to the Meetings folder ("" for the root).
    public var path: String
    public var kind: Kind
    /// A change to them leaves `index` behind: it no longer says what they hold.
    public var children: [TreeNode] = [] { didSet { index = PathIndex() } }
    /// Meetings only, from meeting.json.
    public var title: String?
    public var summaryTemplate: String?
    public var calendarIDs: [UUID]?
    /// The recurring calendar event it was recorded from (MeetingMeta.series).
    public var series: String?
    public var startedAt: Date?
    public var endedAt: Date?
    /// Imported from a Granola export.
    public var granola = false
    /// The recording it was saved from, for a call Oatcake recorded: one that can be carried on (Carry
    /// On Recording). nil for an import, from Granola or from a file: there's no call to record more of.
    public var recording: String?
    /// Who was in it, as meeting.json names them. Read with the tree, so a person's page needn't open every meeting.
    public var participants: [String] = []
    /// What it's tagged, as meeting.json has them and as they're kept (keptTags).
    public var tags: [String] = []
    /// Its category, as meeting.json has it and as it's kept (keptCategory); nil for none.
    public var category: String?
    /// The summary's first line of prose.
    public var preview = ""
    /// Every node below, by path, for a tree as Meetings.tree reads it: finding one needn't look
    /// through each level in turn, and search finds its results in the tree a couple of thousand at a time.
    var index = PathIndex()
    public var id: String { path }

    public var subfolders: [TreeNode] { children.filter { $0.kind == .folder } }
    public var meetings: [TreeNode] { children.filter { $0.kind == .meeting } }

    public func find(_ path: String) -> TreeNode? {
        if self.path == path { return self }
        if !index.nodes.isEmpty { return index.nodes[path] }
        for child in children {
            if child.kind == .folder, path == child.path || path.hasPrefix(child.path + "/") { return child.find(path) }
            if child.path == path { return child }
        }
        return nil
    }

    /// Every meeting at any depth.
    public var allMeetings: [TreeNode] { kind == .meeting ? [self] : children.flatMap(\.allMeetings) }

    /// Every folder below this one, depth first.
    public var allFolders: [TreeNode] { subfolders.flatMap { [$0] + $0.allFolders } }

    /// The same tree, with every node below it in `index`. Each path is there once (a folder's
    /// meetings and folders each have their own name), so it finds what looking level by level finds.
    func indexed() -> TreeNode {
        var nodes: [String: TreeNode] = [:]
        func add(_ node: TreeNode) {
            for child in node.children {
                if nodes[child.path] == nil { nodes[child.path] = child }
                add(child)
            }
        }
        add(self)
        var tree = self
        tree.index = PathIndex(nodes: nodes)
        return tree
    }
}

/// TreeNode.index. Two trees are the same whatever their indexes hold, as an index only says again
/// what their children say.
struct PathIndex: Hashable, Sendable {
    var nodes: [String: TreeNode] = [:]
    static func == (_: PathIndex, _: PathIndex) -> Bool { true }
    func hash(into hasher: inout Hasher) {}
}

/// What meeting.json holds: every key Oatcake writes there, as saving and the importers write this.
/// With no CodingKeys of its own, each property's name is its key. docs/meetings-folder.md describes
/// each one, and MeetingsFolderDocTests holds the two to each other. Oatcake's changes to the file keep
/// the keys it doesn't know, but for saveMeeting on a meeting that isn't in parts (naming its voices
/// later included), which writes the whole file from this.
public struct MeetingMeta: Codable, Equatable, Sendable {
    public var title: String?
    public var startedAt: String?
    public var endedAt: String?
    public var participants: [String]?
    /// Local calendar identifiers only; never store feed addresses or calendar names with a meeting.
    public var calendarIDs: [UUID]?
    /// For a call recorded from a recurring calendar event, that event's UID, which its occurrences
    /// share (CalendarEvent.seriesId), so the series' later calls know their meetings by it, whatever
    /// they're called and wherever they're kept. The invite's own identifier and nothing more: never
    /// a calendar's address or name.
    public var series: String?
    /// "granola" or "quill", for a meeting imported from one of them.
    public var source: String?
    /// The Granola note it was imported from, as a link ending in the note's id: how importing again
    /// knows it's here (knownIds).
    public var granolaNote: String?
    /// The id of the Quill meeting it was imported from, for the same.
    public var quillMeeting: String?
    /// The recording it was saved from (Oatcake's own recordings only).
    public var recording: String?
    /// The summary template it was last regenerated with, by name (Config.summaryTemplates). nil = the
    /// summary instructions.
    public var template: String?
    /// Seconds recorded, for a call that was paused or carried on: its end minus its start counts the
    /// time paused, or between the parts. nil for any other meeting, whose length is that.
    public var length: Double?
    /// Where the recording was paused, in seconds into the meeting, for a call that was: each track's
    /// own, so one pause can be here twice, a moment apart. A regenerated transcript starts a new
    /// paragraph there, as the first one did: the meeting's audio has nothing in it to say so.
    public var pauses: [Double]?
    /// The later parts of a call carried on (Carry On Recording), in order.
    public var carriedOn: [CarriedOnPart]?
    /// Saved from an audio or video file rather than recorded. Imports saved before Carry On Recording came don’t say.
    public var imported: Bool?
    /// What it's tagged ("renewal"), in the order they were added, as normalisedTag keeps them. Added
    /// and taken off in the meeting's header (Meetings.addTag, removeTag).
    public var tags: [String]?
    /// Tags the model suggested with a summary, until each is added or dismissed (Tags.swift).
    public var suggestedTags: [String]?
    /// What it's about ("Acme renewal"), one or none, as keptCategory keeps it: the calls in a category
    /// draw on each other in a brief and in Ask (Categories.swift). Only ever given by you, in the
    /// meeting's header, on Record a call or to a folder's meetings (Meetings.setCategory).
    public var category: String?
    public init() {}
}

public struct MeetingFiles: Equatable, Sendable {
    public var summary: String
    public var transcript: String
    public var notes: String
    public var todo: String
    /// The draft for sharing (Draft for Sharing…), in meetings it has been written for; "" elsewhere.
    public var draft: String
    /// The call's chapters (chapters.md), in meetings they've been written for; "" elsewhere.
    public var chapters: String
    public var meta: MeetingMeta
}

/// A meeting that a search found.
public struct SearchHit: Equatable, Sendable {
    public var path: String
    /// The file the line below is from. nil when every word is in the meeting's title or folder.
    public var file: MeetingFile?
    /// The first line with one of the words, as plain text, cut to start near the word.
    public var line = ""
    /// That line's time in the transcript ("12:34"), when it has one.
    public var stamp: String?
}

public enum MeetingFile: String, CaseIterable, Sendable {
    case summary = "summary.md", transcript = "transcript.md", notes = "notes.md", todo = "todo.md", draft = "draft.md"
    case chapters = "chapters.md"
}

/**
 * The most folded text search keeps between searches. Folded, a meeting's text is about the size
 * of its files: all of a library of 2,000 long meetings (120 MB) is kept. A bigger library has the
 * rest read again each time. What's kept is what was read first rather than what was used last:
 * every search reads the meetings in the same order, so dropping the one used longest ago would
 * drop each just before it's needed, and keep nothing.
 * The MCP server's search keeps up to as much again, in its own process.
 */
let searchCacheLimit = 256 << 20

/**
 * A file as what's kept of it between reads knows it: when it was last changed, its size, and which
 * file it is. The time alone isn't enough on a disk that keeps it to the second or two (an external
 * drive, a network share), where a second change within the same second leaves it as it was. Most
 * changes alter the size too, and a file written whole and renamed into place, as Oatcake and its
 * MCP server write, is another file (inode). Its permissions are part of it as well: a file that
 * can't be read any more reads as blank, as it did before anything was kept of it.
 */
struct FileStamp: Equatable {
    let seconds: Int, nanoseconds: Int, size: Int64, inode: UInt64, mode: UInt16

    init(_ info: stat) {
        seconds = info.st_mtimespec.tv_sec
        nanoseconds = info.st_mtimespec.tv_nsec
        size = info.st_size
        inode = info.st_ino
        mode = info.st_mode
    }

    /// The file as it is now; nil when there's nothing there. Asked of every meeting each time the
    /// tree is read, so without FileManager's dictionary of attributes.
    init?(_ file: URL) {
        var info = stat()
        guard stat(file.path, &info) == 0 else { return nil }
        self.init(info)
    }
}

// Sendable by its lock: `root` never changes, and the caches below are only touched inside `lock`.
public final class Meetings: @unchecked Sendable {
    public let root: URL
    private let lock = NSLock()
    /// Previews, and what each meeting.json says, are re-read only when their file changes, since the
    /// tree is rebuilt on every change in the Meetings folder (Oatcake's own saves included). Dates
    /// in particular are slow to parse.
    private var previews: [String: (FileStamp, String)] = [:]
    private var metas: [String: (FileStamp, TreeNode)] = [:]
    /// Each file's text for search, with case and accents folded away, kept the same way: only the
    /// folded copy, as the text as written is needed only for a meeting that's found. Up to
    /// `searchCacheLimit` bytes of it, counted in `textBytes`.
    private var texts: [String: (stamp: FileStamp, folded: String)] = [:]
    private var textBytes = 0
    /// Each meeting's todo.md, kept the same way: every read of the tree reads the to-dos too (allTodos).
    private var todoTexts: [String: (FileStamp, String)] = [:]

    public init(root: URL) { self.root = root }

    /**
     * The Meetings folder isn't there: moved or renamed in Finder, deleted, or on a drive that isn't
     * plugged in. It's made only on a first run and when it's chosen in Settings, never again by
     * itself: made again empty, it would look like a library with nothing in it, calls would be saved
     * into it, and the meetings wherever it went would look gone (Recordings.tidySaved).
     */
    public var isMissing: Bool { !FileManager.default.isDirectory(root) }

    /// The Meetings folder is there and what's in it can be listed. One that isn't, or can't be (its
    /// permissions say no), reads as empty (tree), though its meetings haven't gone.
    var canBeListed: Bool { (try? FileManager.default.contentsOfDirectory(atPath: root.path)) != nil }

    /// Which of `paths` (meetings, by their path in the Meetings folder) are under a folder that's
    /// there and can't be listed. Such a folder reads as empty too (tree), at any depth, though the
    /// meetings in it haven't gone. One under a folder that isn't there any more has gone.
    func underFoldersThatCantBeListed(_ paths: [String]) -> Set<String> {
        var blocked: [String: Bool] = [:]
        func isBlocked(_ folder: String) -> Bool {
            if let known = blocked[folder] { return known }
            let url = root.appendingPathComponent(folder, isDirectory: true)
            let answer = FileManager.default.isDirectory(url) && (try? FileManager.default.contentsOfDirectory(atPath: url.path)) == nil
            blocked[folder] = answer
            return answer
        }
        return Set(paths.filter { path in
            var folder = ""
            for part in path.split(separator: "/").dropLast() {
                folder = folder.isEmpty ? String(part) : folder + "/" + part
                if isBlocked(folder) { return true }
            }
            return false
        })
    }

    private func preview(_ file: URL) -> String {
        guard let stamp = FileStamp(file) else { return "" }
        if let cached = lock.withLock({ previews[file.path] }), cached.0 == stamp { return cached.1 }
        // Not kept when it can't be read: being let read again needn't change its modified time.
        guard let content = try? readTextIfThere(file) else { return "" }
        let text = String(previewOf(content).prefix(240))
        lock.withLock { previews[file.path] = (stamp, text) }
        return text
    }

    /// A meeting's node as meeting.json describes it, without its name, path or preview.
    private func meetingNode(_ file: URL, stamp: FileStamp) -> TreeNode {
        if let cached = lock.withLock({ metas[file.path] }), cached.0 == stamp { return cached.1 }
        // A hand-edited meeting.json shouldn't hide the meeting. One that can't be read at all isn't
        // kept, as being let read again needn't change its modified time.
        let data = orLog(.files, "Opening a meeting's details", once: true, missingIsFine: true) { try Data(contentsOf: file) }
        let meta = data.flatMap { data in orLog(.files, "Reading a meeting's details", once: true) { try JSONDecoder().decode(MeetingMeta.self, from: data) } }
        let node = TreeNode(name: "", path: "", kind: .meeting, title: meta?.title, summaryTemplate: meta?.template,
                            calendarIDs: meta?.calendarIDs, series: meta?.series, startedAt: parseISO(meta?.startedAt),
                            endedAt: parseISO(meta?.endedAt), granola: meta?.source == "granola",
                            recording: meta?.source == nil && meta?.imported != true ? meta?.recording : nil,
                            participants: meta?.participants ?? [], tags: keptTags(meta?.tags), category: keptCategory(meta?.category))
        if data != nil { lock.withLock { metas[file.path] = (stamp, node) } }
        return node
    }

    /// The folders and meetings, as they are now. A Meetings folder that isn't there reads as empty, and isn't made (isMissing).
    public func tree() -> TreeNode {
        let fm = FileManager.default
        var found = Set<String>()
        func walk(_ rel: String) -> TreeNode? {
            // A link that leads out of the Meetings folder isn't listed: nothing could be read through it.
            guard let full = try? resolveInside(root, rel) else { return nil }
            let name = rel.isEmpty ? root.lastPathComponent : (rel as NSString).lastPathComponent
            // A meeting.json or summary.md that's a link out of the Meetings folder is as good as not there.
            if !rel.isEmpty, let metaFile = fileInside(root, full, "meeting.json"), let stamp = FileStamp(metaFile) {
                found.insert(full.path)
                var node = meetingNode(metaFile, stamp: stamp)
                node.name = name
                node.path = rel
                node.preview = fileInside(root, full, "summary.md").map { preview($0) } ?? ""
                return node
            }
            let entries = orLog(.files, "Listing the Meetings folder", once: true, missingIsFine: true) {
                try fm.contentsOfDirectory(at: full, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
            } ?? []
            var children = entries.filter { fm.isDirectory($0) }.compactMap { walk(rel.isEmpty ? $0.lastPathComponent : rel + "/" + $0.lastPathComponent) }
            // The People folder, where people's notes are kept (PeopleNotes), isn't one of meetings: it's
            // left out, unless it holds meetings already, which keeps it a folder of them.
            if rel.isEmpty { children.removeAll { $0.kind == .folder && isPeopleFolder($0.name) && $0.allMeetings.isEmpty } }
            // Folders first (A–Z), then meetings, newest first.
            children.sort {
                if $0.kind != $1.kind { return $0.kind == .folder }
                return $0.kind == .folder
                    ? $0.name.localizedStandardCompare($1.name) == .orderedAscending
                    : $0.name > $1.name
            }
            return TreeNode(name: name, path: rel, kind: .folder, children: children)
        }
        let tree = (walk("") ?? TreeNode(name: root.lastPathComponent, path: "", kind: .folder)).indexed()
        // What was kept for meetings that have gone (renamed, moved, in the Trash) goes too.
        let inMeeting = { (file: String) in found.contains((file as NSString).deletingLastPathComponent) }
        lock.withLock {
            previews = previews.filter { inMeeting($0.key) }
            metas = metas.filter { inMeeting($0.key) }
            texts = texts.filter { inMeeting($0.key) }
            textBytes = texts.values.reduce(0) { $0 + $1.folded.utf8.count }
            todoTexts = todoTexts.filter { inMeeting($0.key) }
        }
        return tree
    }

    public func read(_ rel: String) throws -> MeetingFiles {
        let dir = try resolveInside(root, rel)
        // A file that's a link out of the Meetings folder reads as empty, as if it weren't there.
        let text = { (name: String) in fileInside(self.root, dir, name).map(readText) ?? "" }
        return MeetingFiles(summary: text("summary.md"), transcript: text("transcript.md"), notes: text("notes.md"),
                            todo: text("todo.md"), draft: text(MeetingFile.draft.rawValue), chapters: text(MeetingFile.chapters.rawValue),
                            meta: fileInside(root, dir, "meeting.json").flatMap { tryJSON(MeetingMeta.self, $0) } ?? MeetingMeta())
    }

    /// One of a meeting's files as it is now, for something to be written from it: "" when it isn't
    /// there, as read() has it, but an error when it's there and can't be read (readTextIfThere).
    public func readIfThere(_ rel: String, _ file: MeetingFile) throws -> String {
        try fileInside(root, try resolveInside(root, rel), file.rawValue).map(readTextIfThere) ?? ""
    }

    /// The saved recording, not the temporary tracks or speaker clips used to process a call.
    public func recordingAudio(_ rel: String) -> URL? {
        // The folder can't be a link out of the Meetings folder (resolveInside); the file can't be a link at all.
        guard !rel.isEmpty, let dir = try? resolveInside(root, rel) else { return nil }
        let file = dir.appendingPathComponent("audio.m4a")
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
        return file
    }

    private func searchable(_ file: URL) -> String {
        guard let stamp = FileStamp(file) else {
            lock.withLock { if let gone = texts.removeValue(forKey: file.path) { textBytes -= gone.folded.utf8.count } }
            return ""
        }
        if let cached = lock.withLock({ texts[file.path] }), cached.stamp == stamp { return cached.folded }
        // Not kept when it can't be read: being let read again needn't change its modified time.
        guard let content = try? readTextIfThere(file) else { return "" }
        var folded = foldedForSearch(content)
        // Kept as UTF-8 in one piece, so counting words in it (matches) doesn't copy it each time.
        folded.makeContiguousUTF8()
        lock.withLock {
            let before = texts.removeValue(forKey: file.path)?.folded.utf8.count ?? 0
            textBytes -= before
            if textBytes + folded.utf8.count <= searchCacheLimit {
                texts[file.path] = (stamp, folded)
                textBytes += folded.utf8.count
            }
        }
        return folded
    }

    /**
     * The meetings that have every word and phrase of `query` (SearchQuery's terms), in the order
     * given, except that those with all of them in their `label` (what the list shows for a meeting:
     * its title and folder) come first. A term can be in the label or anywhere in the meeting's
     * summary, to-dos, notes or transcript. Case and accents don't matter. A hit carries the first
     * line with a term that the label doesn't have, so the list can show why the meeting was found.
     * The query's filters aren't applied here: they need more than a path and a label, so the meetings
     * given are those that pass them (SearchQuery.admits). With `todos` false (to-dos turned off in
     * Settings), todo.md isn't looked in. A search whose task is cancelled (the words have changed, or
     * Ask was stopped) stops looking at the next meeting: `stopped` says so, which on a thread of its
     * own is offTaskThreads(stoppable:) telling it.
     */
    public func search(_ query: String, in meetings: [(path: String, label: String)], todos: Bool = true,
                       stopped: () -> Bool = { Task.isCancelled }) -> [SearchHit] {
        let words = SearchQuery(query).terms.map(foldedForSearch)
        guard !words.isEmpty else { return [] }
        let order: [MeetingFile] = todos ? [.summary, .todo, .notes, .transcript] : [.summary, .notes, .transcript]
        // Those found by their label are the ones listed before every meeting's text has been looked
        // through: first, they stay where they were when the rest arrive.
        var byLabel: [SearchHit] = [], byText: [SearchHit] = []
        for meeting in meetings {
            // Words typed since: what's found from here on would be thrown away.
            guard !stopped() else { break }
            guard let dir = try? resolveInside(root, meeting.path) else { continue }
            let label = foldedForSearch(meeting.label)
            let wanted = words.filter { !label.contains($0) }
            guard !wanted.isEmpty else {
                byLabel.append(SearchHit(path: meeting.path))
                continue
            }
            // A file is read when a word is looked for in it, not before: a summary with every word
            // spares the transcript. Each word is looked for in the files in turn, as when all of them
            // were read first, and the first file with one of them, whose line the hit shows, is read.
            var files: [(MeetingFile, String)] = []
            func text(_ index: Int) -> String {
                while files.count <= index {
                    let file = order[files.count]
                    files.append((file, fileInside(root, dir, file.rawValue).map { searchable($0) } ?? ""))
                }
                return files[index].1
            }
            guard wanted.allSatisfy({ w in order.indices.contains { text($0).contains(w) } }) else { continue }
            byText.append(firstLine(meeting.path, in: dir, files: files, with: wanted))
        }
        return byLabel + byText
    }

    /// A search's hit for a meeting found by its text: the first line, in `files`' order, with one of
    /// the `wanted` terms (folded).
    private func firstLine(_ path: String, in dir: URL, files: [(MeetingFile, String)], with wanted: [String]) -> SearchHit {
        for (file, content) in files where wanted.contains(where: { content.contains($0) }) {
            for raw in (fileInside(root, dir, file.rawValue).map(readText) ?? "").components(separatedBy: "\n") {
                let folded = foldedForSearch(raw)
                guard let word = wanted.first(where: { folded.contains($0) }) else { continue }
                let plain = plainLine(raw)
                guard file == .transcript else { return SearchHit(path: path, file: file, line: excerpt(plain, around: word)) }
                // A transcript line keeps who said it, however far into it the word is.
                var line = excerpt(plain, around: word)
                if let said = firstMatch(transcriptSpeaker, plain), let whole = said[0], let speaker = said[1] {
                    line = "\(speaker): \(excerpt(String(plain.dropFirst(whole.count)), around: word))"
                }
                return SearchHit(path: path, file: file, line: line, stamp: firstMatch(transcriptStamp, raw)?[1] ?? nil)
            }
        }
        return SearchHit(path: path)
    }

    /**
     * What Ask's otherMeetings needs from the meetings, from one read of each one's files rather than
     * a search for each phrase and another read to count words. `found` has, for each meeting, those
     * of `phrases` it has as `search` finds them (every term of one, in its `label` or the files search
     * reads), in the order given. `counts`, for ranking what's found, has how many times each of
     * `words` starts a word in it, in its label and those files, and how many bytes the files have.
     * Words are folded as search folds them. A meeting whose folder has gone is left out. No line is
     * looked for, as a search's hit does: Ask wants only the meetings.
     */
    func matches(of phrases: [String], counting words: [String], in meetings: [(path: String, label: String)],
                 todos: Bool = true) -> (found: [String: [String]], counts: [String: (counts: [Int], length: Int)]) {
        let terms = phrases.map { SearchQuery($0).terms.map(foldedForSearch) }
        let words = words.map(foldedForSearch)
        let order: [MeetingFile] = todos ? [.summary, .todo, .notes, .transcript] : [.summary, .notes, .transcript]
        var found: [String: [String]] = [:]
        var counts: [String: (counts: [Int], length: Int)] = [:]
        for meeting in meetings {
            guard !Task.isCancelled, let dir = try? resolveInside(root, meeting.path) else { continue }
            let files = order.map { fileInside(root, dir, $0.rawValue).map { searchable($0) } ?? "" }
            let label = foldedForSearch(meeting.label)
            // A phrase with nothing to look for (a filter alone) finds nothing, as in search.
            for (phrase, terms) in zip(phrases, terms) where !terms.isEmpty && terms.allSatisfy({ term in label.contains(term) || files.contains { $0.contains(term) } }) {
                found[meeting.path, default: []].append(phrase)
            }
            counts[meeting.path] = (words.map { word in files.reduce(wordStarts(word, in: label)) { $0 + wordStarts(word, in: $1) } },
                                    files.reduce(0) { $0 + $1.utf8.count })
        }
        return (found, counts)
    }

    /// One change to a meeting's files at a time, whichever `Meetings` makes it: a file that's read,
    /// changed and written back mustn't have another change land in between (the summary's to-dos
    /// arriving as one is ticked, say).
    private static let changing = NSLock()

    /// Makes one change under `changing`, and under a lock on the Meetings folder that the MCP
    /// server, another process, takes for its changes too (holdingFolderLock). Neither lock can be
    /// taken twice: `body` mustn't make a change through anything else that takes them.
    func changingFiles<T>(_ body: () throws -> T) throws -> T {
        try Self.changing.withLock { try holdingFolderLock(root) { try body() } }
    }

    /**
     * Writes back what `change` makes of a meeting's meeting.json, read afresh under the locks every
     * other change to a meeting's files takes (changingFiles), with the keys it doesn't touch kept.
     * Every change to part of the file is made here, so none can land between another's read and its
     * write: a title given while a part carried on is saved, say. Left alone when `change` leaves it
     * as it was. One that isn't there, or isn't a JSON object, throws (meetingJSONUnreadable).
     */
    @discardableResult
    func changeMeetingJSON<T>(_ rel: String, _ change: (inout [String: Any]) throws -> T) throws -> T {
        guard !rel.isEmpty else { throw OatcakeError("That isn't a meeting") }
        let dir = try resolveInside(root, rel)
        return try changingFiles {
            guard let data = fileInside(root, dir, "meeting.json").flatMap({ try? Data(contentsOf: $0) }),
                  var meta = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw meetingJSONUnreadable }
            let before = meta as NSDictionary
            let result = try change(&meta)
            if !before.isEqual(to: meta) {
                let written = try JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
                try writeAtomic(dir.appendingPathComponent("meeting.json"), written + Data("\n".utf8))
            }
            return result
        }
    }

    /// Saves an edit made in the app. Only the meeting's Markdown files can be written.
    public func write(_ rel: String, _ file: MeetingFile, _ content: String) throws {
        let target = try resolveInside(root, rel).appendingPathComponent(file.rawValue)
        if content.isEmpty && !FileManager.default.exists(target) { return }
        try changingFiles { try writeAtomic(target, content) }
    }

    /// Saves typing from the app, but only over the file as it was when `loaded` was read from it. If
    /// it has changed since (its summary arrived, or it was edited somewhere else), nothing is written
    /// and this returns false.
    @discardableResult
    public func write(_ rel: String, _ file: MeetingFile, _ content: String, ifUnchangedFrom loaded: String) throws -> Bool {
        try update(rel, file) { $0 == loaded ? content : nil }
    }

    /// Keeps an edit whose file had changed beside that file, for you to take what you want from:
    /// "summary.md" goes to "summary (your version).md", or "… 2" and on if that's taken. Returns the name.
    public func setAside(_ rel: String, _ file: MeetingFile, _ content: String) throws -> String {
        let dir = try resolveInside(root, rel)
        let base = (file.rawValue as NSString).deletingPathExtension
        return try changingFiles {
            var n = 1
            while FileManager.default.exists(dir.appendingPathComponent(asideName(base, n))) { n += 1 }
            try writeAtomic(dir.appendingPathComponent(asideName(base, n)), content)
            return asideName(base, n)
        }
    }

    private func asideName(_ base: String, _ n: Int) -> String { "\(base) (your version\(n > 1 ? " \(n)" : "")).md" }

    /// Reads one of a meeting's files and writes back what `change` makes of it, with no other change to
    /// a meeting's files in between. nil from `change` leaves the file as it is, and returns false.
    @discardableResult
    func update(_ rel: String, _ file: MeetingFile, _ change: (String) throws -> String?) throws -> Bool {
        let dir = try resolveInside(root, rel)
        let target = dir.appendingPathComponent(file.rawValue)
        return try changingFiles {
            // A link out of the Meetings folder isn't read; what's written takes its place (writeAtomic).
            // A file that's there and can't be read stops the change, rather than being written over.
            let now = try fileInside(root, dir, file.rawValue).map(readTextIfThere) ?? ""
            guard let changed = try change(now) else { return false }
            // Unchanged is left alone: an empty file isn't made where there was none.
            if changed != now { try writeAtomic(target, changed) }
            return true
        }
    }

    /// Ticks or unticks a to-do in a meeting's todo.md ("" is the Meetings folder's own), read afresh:
    /// what's on screen may be older than the file, which the summary's to-dos are also added to.
    /// False when it can't be told which to-do it is there now (findTodo): nothing was written.
    @discardableResult
    public func toggleTodo(_ rel: String, _ todo: Todo) throws -> Bool {
        try update(rel, .todo) { OatcakeCore.toggleTodo($0, todo) }
    }

    /// Adds a to-do to the end of a meeting's todo.md ("" is the Meetings folder's own), read afresh.
    public func addTodo(_ rel: String, _ text: String) throws {
        try update(rel, .todo) { OatcakeCore.addTodo($0, text) }
    }

    /// Ticks or unticks the to-do `text` in a meeting's todo.md ("" is the Meetings folder's own),
    /// read afresh (markTodo). False when no to-do there has that text (and `owner`), and an error
    /// when several do: nothing was written.
    func markTodo(_ rel: String, text: String, owner: String?, done: Bool) throws -> Bool {
        try update(rel, .todo) { try OatcakeCore.markTodo($0, text: text, owner: owner, done: done) }
    }

    /// Adds a line to the end of a meeting's notes.md, read afresh, so typing in the window that's
    /// still waiting to be saved goes beside it rather than over it (MeetingEdits).
    func addNote(_ rel: String, _ text: String) throws {
        try update(rel, .notes) { OatcakeCore.addNote($0, text) }
    }

    /// Rewrites a to-do in a meeting's todo.md ("" is the Meetings folder's own), read afresh, or
    /// takes it out when `body` is nil. False when it can't be told which to-do it is there now
    /// (findTodo): nothing was written.
    public func editTodo(_ rel: String, _ todo: Todo, to body: String?) throws -> Bool {
        try update(rel, .todo) { OatcakeCore.editTodo($0, todo, to: body) }
    }

    /// A meeting's todo.md on its own ("" is the Meetings folder's own), without the rest of the
    /// meeting: "" when it has none.
    public func readTodo(_ rel: String) throws -> String {
        fileInside(root, try resolveInside(root, rel), MeetingFile.todo.rawValue).map(readText) ?? ""
    }

    private func checkName(_ name: String) throws -> String {
        let clean = name.trimmed
        if clean.isEmpty || clean.contains("/") || clean.contains(":") {
            throw OatcakeError("Names can't be empty or contain / or :")
        }
        // A name that starts with a dot is hidden, here as in Finder: the folder would be made and never shown.
        if clean.hasPrefix(".") { throw OatcakeError("Names can't start with a dot") }
        return clean
    }

    /// Refuses the People folder's name at the top of the Meetings folder, where it's people's notes'
    /// (PeopleNotes): a folder made, renamed or moved to it would be taken for theirs, or keep notes off.
    private func refusePeopleFolder(in parent: String, _ name: String) throws {
        guard parent.isEmpty, isPeopleFolder(name) else { return }
        throw OatcakeError("“\(name)” at the top of your Meetings folder is where Oatcake keeps people’s notes: choose another name.")
    }

    /// Refuses to overwrite, unless `self` is the item already there (a capitalisation-only rename on a case-insensitive disk).
    private func ensureFree(_ target: URL, self source: URL? = nil) throws {
        let fm = FileManager.default
        guard fm.exists(target) else { return }
        if let source, let a = (try? fm.attributesOfItem(atPath: target.path))?[.systemFileNumber] as? Int,
           let b = (try? fm.attributesOfItem(atPath: source.path))?[.systemFileNumber] as? Int, a == b { return }
        throw OatcakeError("Something called “\(target.lastPathComponent)” is already there")
    }

    /// Renames in place; returns the new relative path.
    @discardableResult
    public func rename(_ rel: String, to newName: String) throws -> String {
        guard !rel.isEmpty else { throw OatcakeError("The Meetings folder itself can't be renamed here") }
        let from = try resolveInside(root, rel)
        let parent = (rel as NSString).deletingLastPathComponent
        let name = try checkName(newName)
        let to = try resolveInside(root, parent.isEmpty ? name : parent + "/" + name)
        if from.path == to.path { return rel }
        try refusePeopleFolder(in: parent, name)
        try ensureFree(to, self: from)
        try FileManager.default.moveItem(at: from, to: to)
        return relativePath(to, to: root)
    }

    /// Moves into another folder; returns the new relative path.
    @discardableResult
    public func move(_ rel: String, into folder: String) throws -> String {
        let from = try resolveInside(root, rel)
        let name = (rel as NSString).lastPathComponent
        let to = try resolveInside(root, folder.isEmpty ? name : folder + "/" + name)
        if to.path == from.path { return rel }
        if to.path.hasPrefix(from.path + "/") { throw OatcakeError("A folder can't go inside itself") }
        try refusePeopleFolder(in: folder, name)
        try ensureFree(to)
        try FileManager.default.moveItem(at: from, to: to)
        return relativePath(to, to: root)
    }

    /**
     * Gives a meeting a new title: in meeting.json (its other keys are kept) and in its folder's name,
     * which keeps its date. Returns the meeting's path afterwards. When a folder with the new name is
     * already there, only the title changes.
     */
    @discardableResult
    public func retitle(_ rel: String, to title: String) throws -> String {
        let clean = title.trimmed
        guard !clean.isEmpty else { throw OatcakeError("Give the meeting a title") }
        try changeMeetingJSON(rel) { $0["title"] = clean }
        let name = (rel as NSString).lastPathComponent
        guard let date = name.range(of: folderDate, options: .regularExpression) else { return rel }
        return (try? rename(rel, to: safeName(String(name[date]) + clean))) ?? rel
    }

    /// Keeps the summary template a meeting was regenerated with, in meeting.json (its other keys are
    /// kept). nil = the summary instructions.
    public func setSummaryTemplate(_ rel: String, _ name: String?) throws {
        try changeMeetingJSON(rel) { meta in
            if meta["template"] as? String == name { return }
            if let name { meta["template"] = name } else { meta.removeValue(forKey: "template") }
        }
    }

    /// Tags a meeting `typed`, as addingTag adds it (`known` being the tags in use, for its capitals),
    /// in its meeting.json as it is now. Returns its tags afterwards.
    @discardableResult
    public func addTag(_ rel: String, _ typed: String, spelledAs known: [String] = []) throws -> [String] {
        try changeTags(rel) { addingTag(typed, to: $0, spelledAs: known) }
    }

    /// Takes a tag off a meeting, in whatever capitals it has there. Returns its tags afterwards.
    @discardableResult
    public func removeTag(_ rel: String, _ tag: String) throws -> [String] {
        try changeTags(rel) { $0.filter { !sameTag($0, tag) } }
    }

    /**
     * Writes back what `change` makes of a meeting's tags, read afresh from its meeting.json, with the
     * file's other keys kept (as retitling keeps them) and none at all written as no key. An app over
     * MCP may be changing the meeting too, and a tag added in the window mustn't write back over one
     * taken off a moment before (changeMeetingJSON).
     */
    private func changeTags(_ rel: String, _ change: ([String]) -> [String]) throws -> [String] {
        try changeMeetingJSON(rel) { meta in
            // Tags of another type, from a hand edit, aren't written over: they'd be lost.
            let had = meta["tags"] is NSNull ? nil : meta["tags"]
            guard had == nil || had is [String] else { throw OatcakeError("This meeting's tags in meeting.json can't be read") }
            let tags = change(keptTags(had as? [String]))
            if tags == had as? [String] ?? [] { return tags }
            if tags.isEmpty { meta.removeValue(forKey: "tags") } else { meta["tags"] = tags }
            return tags
        }
    }

    @discardableResult
    public func createFolder(in parent: String, named name: String) throws -> String {
        let clean = try checkName(name)
        try refusePeopleFolder(in: parent, clean)
        let target = try resolveInside(root, parent.isEmpty ? clean : parent + "/" + clean)
        try ensureFree(target)
        try requireMeetingsFolder(root)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        return relativePath(target, to: root)
    }

    /// Moves a meeting or folder to the Trash. Returns where it is in the Trash, to put it back from.
    @discardableResult
    public func trash(_ rel: String) throws -> URL? {
        guard !rel.isEmpty else { throw OatcakeError("The Meetings folder itself can't be moved to the Trash") }
        var inTrash: NSURL?
        try FileManager.default.trashItem(at: try resolveInside(root, rel), resultingItemURL: &inTrash)
        return inTrash as URL?
    }

    /// Undo for Move to Trash: puts `trashed` back at `rel`, unless something else has taken its place
    /// meanwhile or the folder it was in has gone.
    public func putBack(_ trashed: URL, to rel: String) throws {
        let target = try resolveInside(root, rel)
        try ensureFree(target)
        guard FileManager.default.isDirectory(target.deletingLastPathComponent()) else {
            throw OatcakeError("The folder “\(((rel as NSString).deletingLastPathComponent as NSString).lastPathComponent)” isn't there any more")
        }
        try FileManager.default.moveItem(at: trashed, to: target)
    }

    /**
     * The folder a calendar event's recording goes in: the folder named like the event (punctuation
     * ignored, so "John & Jane 1:1" finds "John & Jane 1-1"), by its own name or its whole path. With no
     * such folder, it goes where the latest meeting of its series is (a "Weekly sync" kept in Team
     * stays in Team; see latestMeeting). Failing that, a recurring event gets a new top-level folder
     * named after it (but for one named like the People folder), and a one-off goes at the top level. `tree` is the one the app has just read,
     * when it has: the Meetings folder isn't walked again while the call waits to be recorded.
     */
    public func folderForEvent(title: String, recurring: Bool, series: String? = nil, in tree: TreeNode? = nil) throws -> String {
        let tree = tree ?? self.tree()
        if let match = matchingFolder(title, in: tree) { return match }
        if let earlier = latestMeeting(titled: title, series: series, in: tree) { return (earlier.path as NSString).deletingLastPathComponent }
        // Named as Record a call's pop-up names it (newFolderName). While the Meetings folder isn't
        // there, it's made with the meeting once that's saved: making it now would make that again. A
        // call named like the People folder, which isn't one of meetings, goes at the top level.
        let name = newFolderName(forCall: title)
        if !recurring || isPeopleFolder(name) { return "" }
        if isMissing { return name }
        return FileManager.default.exists(try resolveInside(root, name)) ? name : try createFolder(in: "", named: name)
    }

    /// Every meeting's todo.md, for the combined To-dos page. Meetings without one are left out.
    public func allTodos() -> [MeetingTodos] { allTodos(in: tree()) }

    /// The same, for a tree that has just been read: the Meetings folder isn't walked a second time.
    public func allTodos(in tree: TreeNode) -> [MeetingTodos] {
        var out: [MeetingTodos] = []
        for meeting in tree.allMeetings {
            guard let dir = try? resolveInside(root, meeting.path), let file = fileInside(root, dir, "todo.md"),
                  let stamp = FileStamp(file) else { continue }
            out.append(MeetingTodos(path: meeting.path, title: meetingTitle(meeting), startedAt: meeting.startedAt, todo: todoText(file, stamp)))
        }
        // To-dos added on the To-dos page itself live in the Meetings folder's own todo.md.
        if let own = fileInside(root, root.standardizedFileURL, "todo.md"), FileManager.default.exists(own) { out.insert(MeetingTodos(path: "", title: "To-dos", startedAt: nil, todo: readText(own)), at: 0) }
        return out
    }

    /// A meeting's todo.md, as `stamp` finds it now: read again only when it has changed.
    private func todoText(_ file: URL, _ stamp: FileStamp) -> String {
        if let cached = lock.withLock({ todoTexts[file.path] }), cached.0 == stamp { return cached.1 }
        // Blank when it can't be read, as readText has it, and not kept: being let read again needn't change its stamp.
        guard let text = try? readTextIfThere(file) else { return "" }
        lock.withLock { todoTexts[file.path] = (stamp, text) }
        return text
    }
}

/// Throws, saying so, when the Meetings folder isn't there (Meetings.isMissing): a meeting or folder
/// saved into it would make it again, empty. A call waits under Who's who until it's back.
public func requireMeetingsFolder(_ root: URL) throws {
    guard Meetings(root: root).isMissing else { return }
    throw OatcakeError("Your Meetings folder isn’t there (\((root.path as NSString).abbreviatingWithTildeInPath)). It may have been moved or renamed, or be on a drive that isn’t plugged in: put it back, or choose it again in Settings › Storage.")
}

/// Why a change to part of meeting.json wasn't made: the file isn't there, or isn't a JSON object.
let meetingJSONUnreadable = OatcakeError("This meeting's details (meeting.json) can't be read")

public struct MeetingTodos: Equatable, Sendable {
    /// The meeting, relative to the Meetings folder; "" for the Meetings folder's own list.
    public var path: String
    public var title: String
    public var startedAt: Date?
    /// todo.md's text.
    public var todo: String
}

/// The folder (by its own name, or its whole path) named like a title, ignoring punctuation.
/// A title that is all punctuation matches nothing.
public func matchingFolder(_ title: String, in tree: TreeNode) -> String? {
    let key = loose(title)
    guard !key.isEmpty else { return nil }
    let folders = tree.allFolders.map(\.path)
    return folders.first { loose(($0 as NSString).lastPathComponent) == key } ?? folders.first { loose($0) == key }
}

/**
 * Whether a meeting recorded from the recurring event `recorded` (MeetingMeta.series) is of the
 * series `series`. Google's "this and following events" splits a series in two, and the later
 * part's identifier is the first's with "_R" and the date and time it starts from
 * ("abc_R20261209T160000@google.com"): moving a weekly call to another time does that, and it's
 * still the same call, so that ending is left out of both.
 */
public func sameSeries(_ recorded: String?, _ series: String) -> Bool {
    let unsplit = { (id: String) in id.replacingOccurrences(of: #"_R\d{8}T\d{6}Z?"#, with: "", options: .regularExpression) }
    return recorded.map(unsplit) == unsplit(series)
}

/**
 * The most recent meeting of a call's series: the latest recorded from the same recurring calendar
 * event (`series`, MeetingMeta.series), whatever it's called, when there's one. Otherwise the latest
 * with this title, compared as loosely as folder names are, and for a call with a series not one
 * recorded from another: a title like "1:1" can be several people's.
 */
public func latestMeeting(titled title: String, series: String? = nil, in tree: TreeNode) -> TreeNode? {
    let latest = { (meetings: [TreeNode]) in meetings.max { ($0.startedAt ?? .distantPast, $0.name) < ($1.startedAt ?? .distantPast, $1.name) } }
    if let series, let same = latest(tree.allMeetings.filter { sameSeries($0.series, series) }) { return same }
    let key = loose(title)
    guard !key.isEmpty else { return nil }
    return latest(tree.allMeetings.filter { loose(meetingTitle($0)) == key && (series == nil || $0.series == nil) })
}

/// The summary template a call with this title starts with: the one its series' latest saved meeting
/// was written with (latestMeeting), while that's still a template. nil is the summary instructions.
/// Asked wherever a calendar call's recording starts (Record a call, a reminder's button, the "On a
/// call?" notice), so a weekly call gets the same summary however it was started.
public func suggestedSummaryTemplate(for title: String, series: String? = nil, in tree: TreeNode?, config: Config) -> String? {
    guard let tree, let earlier = latestMeeting(titled: title, series: series, in: tree) else { return nil }
    return config.summaryTemplate(named: earlier.summaryTemplate)?.name
}

/// A meeting's folder name: "2026-11-05 1400 Weekly sync", in local time, made as every folder
/// named after a title is (safeName).
public func meetingFolderName(title: String, startedAt: Date) -> String {
    let clean = title.trimmed
    return safeName("\(folderStamp(startedAt)) \(clean.isEmpty ? "Call" : clean)")
}

/**
 * The name versions before this one gave a meeting's folder, by a rule of its own: it made a "\" a
 * "-" and kept runs of spaces, where safeName keeps the one and joins the other. Only for a save
 * tried again after a failure, which goes back into the folder its first try made (saveMeeting).
 */
func earlierMeetingFolderName(title: String, startedAt: Date) -> String {
    let clean = title.replacingOccurrences(of: #"[/:\\]"#, with: "-", options: .regularExpression).trimmed
    return fittingName("\(folderStamp(startedAt)) \(clean.isEmpty ? "Call" : clean)")
}

/// "2026-11-05 1400", in local time: what a meeting's folder name starts with.
private func folderStamp(_ date: Date) -> String {
    let c = gregorian.dateComponents([.year, .month, .day, .hour, .minute], from: date)
    return String(format: "%04d-%02d-%02d %02d%02d", c.year!, c.month!, c.day!, c.hour!, c.minute!)
}

/**
 * `name`, with `suffix` (" (2)") after it, cut at a whole character to what a folder's name can
 * have: 255 bytes of UTF-8, and 255 UTF-16 units with its accents taken apart, which is what the
 * Mac's own disk counts ("ǜ" is two bytes but three units). A longer name can't be made at all.
 * The title in meeting.json is kept whole.
 */
func fittingName(_ name: String, then suffix: String = "") -> String {
    let units = { (text: String) in text.decomposedStringWithCanonicalMapping.utf16.count }
    var bytes = suffix.utf8.count, decomposed = units(suffix)
    var end = name.startIndex
    for character in name {
        bytes += character.utf8.count
        decomposed += units(String(character))
        guard bytes <= 255, decomposed <= 255 else { return String(name[..<end]).trimmed + suffix }
        end = name.index(after: end)
    }
    return name + suffix
}

/**
 * A folder name made from free text: the one rule for every folder Oatcake names after a title, a
 * meeting's (with its date in front), a recurring call's and an imported series'. No "/" or ":"
 * (each becomes "-"), a run of spaces, tabs or line breaks as one space, no dots to start with,
 * which would make a hidden folder (or "." and "..") that the app never shows, and no longer than a
 * folder's name can be (fittingName). A call's and a series' folders are looked for by this name,
 * so it mustn't change for a title it has made a folder for: see oneRuleForFolderNames.
 */
public func safeName(_ name: String) -> String {
    fittingName(name.replacingOccurrences(of: "[/:]", with: "-", options: .regularExpression)
        .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        .replacingOccurrences(of: #"^[.\s]+"#, with: "", options: .regularExpression).trimmed)
}

/// The title a meeting goes by wherever it's shown or named: the one in meeting.json, or, when that
/// has none or a blank one, its folder's name without the date it starts with ("Planning" for
/// "2026-11-05 1400 Planning").
public func meetingTitle(_ title: String?, folder name: String) -> String {
    if let title, !title.trimmed.isEmpty { return title }
    return withoutFolderDate(name)
}

/// The title a meeting in the tree goes by (meetingTitle(_:folder:)).
public func meetingTitle(_ node: TreeNode) -> String { meetingTitle(node.title, folder: node.name) }

/// The title a meeting goes by (meetingTitle(_:folder:)), from its path and its meeting.json.
func titleOfMeeting(_ rel: String, _ meta: MeetingMeta) -> String {
    meetingTitle(meta.title, folder: (rel as NSString).lastPathComponent)
}

/// The date and time a meeting's folder name starts with: "2026-11-05 1400 ".
private let folderDate = #"^\d{4}-\d{2}-\d{2} \d{4} "#

/// A meeting folder's name without the date it starts with.
func withoutFolderDate(_ name: String) -> String {
    name.replacingOccurrences(of: folderDate, with: "", options: .regularExpression)
}

/// A meeting folder's name: its date, a time or not, and its title. Made once: a link to a meeting
/// is worked out each time an answer in Ask with one in it is drawn (meetingLinkText).
private let meetingFolderName = try! NSRegularExpression(pattern: #"^(\d{4})-(\d\d)-(\d\d)(?: \d{4})? (.+)$"#)

/// "Team 51 – Leads sync · 29 Oct" for the folder "…/2026-10-29 1630 Team 51 – Leads sync": what a
/// link to a meeting reads as, its date written as the Mac's region writes one (and with its year
/// when that isn't this one). nil for a folder that isn't named like a meeting.
public func meetingLinkText(_ rel: String, now: Date = Date(), locale: Locale = .autoupdatingCurrent) -> String? {
    let name = rel.split(separator: "/").last.map(String.init) ?? rel
    guard let m = meetingFolderName.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)),
          let year = Range(m.range(at: 1), in: name).flatMap({ Int(name[$0]) }),
          let month = Range(m.range(at: 2), in: name).flatMap({ Int(name[$0]) }),
          let day = Range(m.range(at: 3), in: name).flatMap({ Int(name[$0]) }),
          let title = Range(m.range(at: 4), in: name).map({ String(name[$0]) }) else { return nil }
    // Midday, so the day is the folder's whatever the clocks did that night.
    let parts = DateComponents(calendar: gregorian, year: year, month: month, day: day, hour: 12)
    guard parts.isValidDate, let date = parts.date else { return nil }
    return "\(title.replacingOccurrences(of: "]", with: "\\]")) · \(compactDate(date, now: now, locale: locale))"
}

/// Letters and digits only (any script), for matching names that differ only in punctuation.
public func loose(_ name: String) -> String {
    String(name.lowercased().unicodeScalars.filter { CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0) }.map(Character.init))
}

// MARK: - Reading meeting files

/**
 * Drops the block older meeting files open with: a "# Title" line followed by "- **Date:** …"
 * style metadata lines. The meeting view shows that information from meeting.json instead. Only
 * that block: the lines are the ones older versions and the first Granola import wrote (Date,
 * Participants, Granola note, Granola folders), and a "# Title" without any of them under it is a
 * summary's own heading, which stays, as does a bullet of the summary's that happens to start bold.
 */
public func stripHeader(_ markdown: String) -> String {
    let lines = markdown.components(separatedBy: "\n")
    var i = 0
    while i < lines.count, lines[i].trimmed.isEmpty { i += 1 }
    guard i < lines.count, lines[i].range(of: #"^#\s"#, options: .regularExpression) != nil else { return markdown }
    i += 1
    var metadata = 0
    while i < lines.count {
        if lines[i].range(of: #"^\s*[-*]\s+\*\*(Date|Participants|Granola note|Granola folders):\*\*"#, options: .regularExpression) != nil {
            metadata += 1
        } else if !lines[i].trimmed.isEmpty, lines[i].trimmed.range(of: #"^-{3,}$"#, options: .regularExpression) == nil {
            break
        }
        i += 1
    }
    return metadata > 0 ? lines[i...].joined(separator: "\n") : markdown
}

/// A meeting file's content for reading: older files' title block and Granola's lone "## Summary" heading are dropped.
public func forReading(_ markdown: String) -> String {
    stripHeader(markdown).replacingOccurrences(of: #"^\s*#{1,3}\s+Summary\s*\n"#, with: "", options: [.regularExpression, .caseInsensitive])
}

/// The first line of prose in a summary, as plain text, for the meeting list.
public func previewOf(_ summary: String) -> String {
    for raw in stripHeader(summary).components(separatedBy: "\n") {
        let line = raw.trimmed
        if line.isEmpty || line.hasPrefix("#") || line.range(of: #"^-{3,}$"#, options: .regularExpression) != nil { continue }
        return plainLine(line)
    }
    return ""
}

/// One line of a meeting's Markdown as plain text, for the meeting list: no heading or list marker,
/// emphasis, link address or [mm:ss] time.
func plainLine(_ line: String) -> String {
    line.trimmed
        .replacingOccurrences(of: #"^#{1,6}\s+"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: #"^[-*]\s+(\[[ xX]\]\s+)?"#, with: "", options: .regularExpression)
        // Granola escapes Markdown characters ("Updates \& Welcomes").
        .replacingOccurrences(of: #"\\([\\`*_{}\[\]()#+\-.!~&<>|])"#, with: "$1", options: .regularExpression)
        .replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        .replacingOccurrences(of: "\\s*\\[\(stampForm)\\]", with: "", options: .regularExpression)
        // A to-do that ended with its time ("… — Jane — [12:34]") is left with the dash before it.
        .replacingOccurrences(of: #"\s+[—–-]\s*$"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: "[*_`]", with: "", options: .regularExpression)
        .trimmed
}

/// Text with case and accents folded away, so a search for "cafe" finds "Café".
func foldedForSearch(_ text: String) -> String {
    text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
}

/**
 * How many times `word` starts a word in `text`: "plan" counts in "plan" and "planning", not in
 * "explain". Only ASCII letters and digits join onto a word, so in a script written without spaces
 * between words (Chinese, Japanese) it's every time the word is there.
 */
func wordStarts(_ word: String, in text: String) -> Int {
    var word = word, text = text
    return word.withUTF8 { w in
        text.withUTF8 { t in
            guard let wordStart = w.baseAddress, let textStart = t.baseAddress, !w.isEmpty else { return 0 }
            var count = 0, from = 0
            while t.count - from >= w.count, let found = memmem(textStart + from, t.count - from, wordStart, w.count) {
                let at = UnsafeRawPointer(textStart).distance(to: UnsafeRawPointer(found))
                if at == 0 || !isASCIIWordByte(t[at - 1]) { count += 1 }
                from = at + 1
            }
            return count
        }
    }
}

private func isASCIIWordByte(_ byte: UInt8) -> Bool {
    (0x30...0x39).contains(byte) || (0x41...0x5A).contains(byte) || (0x61...0x7A).contains(byte)
}

/**
 * How many times words start a word in some texts, as wordStarts counts them, from the texts read
 * once: each run of ASCII letters and digits in them once, in order, with how many times it's there.
 * A word of ASCII letters and digits can only start a word where a run starts (anywhere else it
 * follows one of the run's), and it does when the run begins with it; so its count is how many runs
 * do, those from the word itself up to the first that can't ("plan" up to "plao"), found by binary
 * search however long the texts are. Any other word can start inside a run of other bytes (in a
 * script written without spaces, or inside a Cyrillic word), so it isn't counted here.
 */
struct WordStarts: Sendable {
    /// The runs in byte order, one after another; where each ends; how many times those up to it are there.
    private let runs: [UInt8]
    private let ends: [UInt32]
    private let upTo: [UInt32]

    init(_ texts: [String]) {
        var times: [String: UInt32] = [:]
        for var text in texts {
            text.withUTF8 { bytes in
                var start = -1
                for at in 0...bytes.count {
                    if at < bytes.count, isASCIIWordByte(bytes[at]) {
                        if start < 0 { start = at }
                    } else if start >= 0 {
                        times[String(decoding: UnsafeBufferPointer(rebasing: bytes[start..<at]), as: UTF8.self), default: 0] += 1
                        start = -1
                    }
                }
            }
        }
        let sorted = times.keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        var runs: [UInt8] = [], ends: [UInt32] = [], upTo: [UInt32] = []
        runs.reserveCapacity(sorted.reduce(0) { $0 + $1.utf8.count })
        ends.reserveCapacity(sorted.count)
        upTo.reserveCapacity(sorted.count)
        var total: UInt32 = 0
        for run in sorted {
            runs.append(contentsOf: run.utf8)
            ends.append(UInt32(runs.count))
            total += times[run] ?? 0
            upTo.append(total)
        }
        self.runs = runs
        self.ends = ends
        self.upTo = upTo
    }

    /// A word (folded) as these counts look for it; nil when it isn't one they answer for, being
    /// other than ASCII letters and digits. Made once for a word, however many texts are asked.
    struct Word {
        let bytes: [UInt8]
        /// Where the runs that start with it end: the word with its last byte one more ("plao").
        let after: [UInt8]

        init?(_ word: String) {
            guard word.utf8.allSatisfy(isASCIIWordByte) else { return nil }
            bytes = Array(word.utf8)
            after = bytes.isEmpty ? [] : bytes.dropLast() + [bytes[bytes.count - 1] + 1]
        }
    }

    /// How many times `word` starts a word in the texts.
    func count(_ word: Word) -> Int {
        guard !word.bytes.isEmpty else { return 0 }
        let first = firstRun(notBefore: word.bytes), after = firstRun(notBefore: word.after)
        return after == first ? 0 : Int(upTo[after - 1]) - (first == 0 ? 0 : Int(upTo[first - 1]))
    }

    private func firstRun(notBefore key: [UInt8]) -> Int {
        runs.withUnsafeBufferPointer { runs in
            key.withUnsafeBufferPointer { key in
                var low = 0, high = ends.count
                while low < high {
                    let middle = (low + high) / 2
                    let start = middle == 0 ? 0 : Int(ends[middle - 1]), length = Int(ends[middle]) - start
                    let order = memcmp(runs.baseAddress! + start, key.baseAddress!, min(length, key.count))
                    if order < 0 || (order == 0 && length < key.count) { low = middle + 1 } else { high = middle }
                }
                return low
            }
        }
    }
}

/**
 * What's typed in search: the words and phrases to look for, and the filters that narrow which
 * meetings are looked through.
 *
 * - A phrase is in straight or curly double quotes and is looked for whole. One left open runs to
 *   the end, so the results narrow as it's typed. `""` is nothing, and a single quote or apostrophe
 *   is part of a word ("don't").
 * - `folder:x`, `with:x`, `tag:x` and `category:x`, in any case, are filters, with x in quotes if it
 *   has spaces (`with:"Jane Doe"`). One with nothing after it is left out. Any other word with a colon in it
 *   ("12:30", "re:launch") is a word like the rest.
 *
 * Find reads what's typed in it with `filters` false: it has no meetings to narrow.
 */
public struct SearchQuery: Equatable, Sendable {
    /// The words and phrases, as typed. A meeting needs every one, found as it is (with case and
    /// accents folded away), in its title, folder or text.
    public var terms: [String] = []
    /// What `folder:` asks for: the meeting's folder path has to have each.
    public var folders: [String] = []
    /// What `with:` asks for: someone who took part has to have each in their name.
    public var people: [String] = []
    /// What `tag:` asks for, as tags are kept (normalisedTag): the meeting has to have each tag.
    public var tags: [String] = []
    /// What `category:` asks for, as categories are kept (keptCategory): the meeting's has to be each.
    public var categories: [String] = []

    public init(_ text: String, filters: Bool = true) {
        let quotes: Set<Character> = ["\"", "“", "”"]
        let chars = Array(text)
        var i = 0
        // From just after an opening quote to the closing one, or to the end; past the closing quote.
        func phrase() -> String {
            let start = i
            while i < chars.count, !quotes.contains(chars[i]) { i += 1 }
            defer { i += 1 }
            return String(chars[start..<i]).trimmed
        }
        while i < chars.count {
            if chars[i].isWhitespace {
                i += 1
            } else if quotes.contains(chars[i]) {
                i += 1
                let typed = phrase()
                if !typed.isEmpty { terms.append(typed) }
            } else {
                let start = i
                while i < chars.count, !chars[i].isWhitespace, !quotes.contains(chars[i]) { i += 1 }
                let word = String(chars[start..<i])
                guard filters, let colon = word.firstIndex(of: ":") else {
                    terms.append(word)
                    continue
                }
                let key = word[..<colon].lowercased()
                guard ["folder", "with", "tag", "category"].contains(key) else {
                    terms.append(word)
                    continue
                }
                var value = String(word[word.index(after: colon)...])
                // `with:"Jane Doe"`: the value is the phrase straight after the colon.
                if value.isEmpty, i < chars.count, quotes.contains(chars[i]) {
                    i += 1
                    value = phrase()
                }
                if value.isEmpty { continue }
                switch key {
                case "folder": folders.append(value)
                case "with": people.append(value)
                case "category": if let category = keptCategory(value) { categories.append(category) }
                // `tag:#renewal` is the tag renewal, as typing it in a meeting's tags is. `tag:#` is nothing.
                default: if let tag = normalisedTag(value) { tags.append(tag) }
                }
            }
        }
    }

    /// Nothing to look for and nothing to narrow by: what's typed is spaces, `""` or a filter with
    /// no value.
    public var isEmpty: Bool { terms.isEmpty && folders.isEmpty && people.isEmpty && tags.isEmpty && categories.isEmpty }

    /// The terms that `text` doesn't have, as typed: [] when it has every one. Case and accents are
    /// folded away, as `Meetings.search` folds them: this is how search matches a meeting's title and
    /// folder before every meeting's text has been looked through.
    public func missing(from text: String) -> [String] {
        let folded = foldedForSearch(text)
        return terms.filter { !folded.contains(foldedForSearch($0)) }
    }

    /**
     * Whether a meeting passes every filter: the path of the folder it's in has each `folder:`
     * value, so the folders inside that one count too, and its own name doesn't; and someone it lists
     * as taking part has each `with:` value in their name; and it has each `tag:` tag, the whole
     * tag (`tag:plan` isn't "planning"); and its category is each `category:` value, the whole of it
     * too (TreeNode.hasTag and isInCategory, which the sidebar's Tags and Categories list by as
     * well). A meeting at the top level is in no folder, so `folder:` leaves it out. Folded as search
     * folds its words.
     */
    public func admits(_ meeting: TreeNode) -> Bool {
        let folder = foldedForSearch((meeting.path as NSString).deletingLastPathComponent)
        let names = meeting.participants.map(foldedForSearch)
        return folders.allSatisfy { folder.contains(foldedForSearch($0)) }
            && people.allSatisfy { person in names.contains { $0.contains(foldedForSearch(person)) } }
            && tags.allSatisfy(meeting.hasTag)
            && categories.allSatisfy(meeting.isInCategory)
    }
}

/// The time a transcript line starts with: "**[12:34] Jane:** …".
private let transcriptStamp = try! NSRegularExpression(pattern: "^\\**\\[(\(stampForm))\\]")

/// Who is speaking in a transcript line once it's plain text: "Jane Doe: …".
private let transcriptSpeaker = try! NSRegularExpression(pattern: #"^([^:]{1,60}):\s+"#)

/// A long line cut to start a few words before `word` (already folded), so the word shows in the two
/// lines the meeting list has room for.
func excerpt(_ line: String, around word: String) -> String {
    let lead = 40
    let folded = foldedForSearch(line)
    guard let found = folded.range(of: word) else { return line }
    // Folding can change a line's length by a character or two; this only decides where the excerpt starts.
    let offset = folded.distance(from: folded.startIndex, to: found.lowerBound)
    guard offset > lead, offset < line.count else { return line }
    // Start at a word, not in the middle of one.
    let from = line.index(line.startIndex, offsetBy: offset - lead)
    let start = line[from...].firstIndex(of: " ").map { line.index(after: $0) } ?? from
    return "…" + line[start...]
}
