// People's notes: a Markdown file for each person with a page, in a People folder at the top of the
// Meetings folder ("People/Jane Smith.md"), to read and edit on their page in Oatcake or in any other
// editor. The file is yours: Oatcake makes it with a "## Notes" heading and after that writes only
// what you type into it. The folder isn't one of meetings, so the tree (the sidebar, folder pages),
// the MCP server and the folder a call is recorded into leave it out. A People folder that already
// holds meetings isn't taken over: it stays a folder of meetings, and notes are off until it's renamed.

import Foundation

/// The folder people's notes are kept in, at the top of the Meetings folder.
public let peopleFolder = "People"

/// Whether a folder at the top of the Meetings folder, by its name, is the People folder: whatever
/// its capitals, as the Mac's usual disk doesn't tell "people" from "People".
public func isPeopleFolder(_ name: String) -> Bool {
    name.compare(peopleFolder, options: .caseInsensitive) == .orderedSame
}

/// What a person's file is made with: the heading their notes go under, and nothing else.
public let newNotes = "## Notes\n"

/**
 * The name a person's file goes by, without ".md": their name without a note in brackets after it,
 * made safe as a folder's name is (safeName: "/" and ":" become "-", no dot to start with), and short
 * enough to end in ".md". "" for a name with nothing left: nobody's file.
 */
public func notesFileStem(_ name: String) -> String {
    String(fittingName(safeName(plainName(name)), then: ".md").dropLast(3))
}

/// What a person and a file are matched by: the file's name as people are told apart (personKey), so
/// "jane smith.md" is Jane Smith's, and so is a sync's "Jane Smith (conflicted copy).md".
public func notesKey(_ name: String) -> String { personKey(notesFileStem(name)) }

/// Notes with nothing in them but headings and blank lines: a new file's "## Notes", say. They've
/// nothing to give the model.
public func notesAreEmpty(_ text: String) -> Bool {
    text.components(separatedBy: .newlines).allSatisfy { line in
        let line = line.trimmed
        return line.isEmpty || line.range(of: #"^#{1,6}(\s|$)"#, options: .regularExpression) != nil
    }
}

/**
 * Everyone with a page, as the People page lists them: each person in a saved meeting and each voice
 * Oatcake recognises (by name), under the name their page has. A label like "Voice 2" has no page.
 */
public func peopleWithPages(in tree: TreeNode?, voices: [String]) -> [String] {
    people(in: tree, voices: voices.map { KnownVoice(name: $0, calls: 0) }, items: [], myName: "", todos: false)
        .filter { isAPerson($0.name) }.map(\.name)
}

/// The name of the People folder that holds meetings, as the tree has it (Meetings.tree keeps it only
/// then): notes are off while it's there. nil when there's none.
public func peopleNotesHeldBy(_ tree: TreeNode) -> String? {
    tree.children.first { isPeopleFolder($0.name) }?.name
}

/// A file in the People folder: one person's notes.
public struct NotesFile: Equatable, Sendable, Identifiable {
    /// Its name in the People folder: "Jane Smith.md".
    public var name: String
    /// Whose it is, by its name without ".md" or a note in brackets: "Jane Smith".
    public var person: String
    /// What it's matched to a person by (notesKey).
    public var key: String
    public var modified: Date?
    /// Something stands in its place that can't be read as a file: iCloud's placeholder for one it
    /// hasn't downloaded (".Jane Smith.md.icloud"), a folder, or a link out of the Meetings folder.
    /// It's never written over.
    public var unreadable = false
    public var id: String { name }

    public init(name: String, person: String, key: String, modified: Date? = nil, unreadable: Bool = false) {
        (self.name, self.person, self.key, self.modified, self.unreadable) = (name, person, key, modified, unreadable)
    }
}

/// Whether notes are kept.
public enum PeopleNotesState: Equatable, Sendable {
    case on
    /// The People folder (named as it's written) holds meetings: Oatcake doesn't take it over.
    case heldByMeetings(String)
    /// The Meetings folder isn't there (Meetings.isMissing): nothing is made in it, the People folder included.
    case noMeetingsFolder
}

/// What making everyone's files did.
public enum NotesMade: Equatable, Sendable {
    /// These files were made (none, when everyone had one).
    case made([String])
    /// Notes are off: no Meetings folder, or a People folder of meetings.
    case off
    /// The People folder can't be written, or can't be made.
    case cannotWrite
}

/// What renaming a voice did to its person's file.
public enum NotesRenamed: Equatable, Sendable {
    /// Nothing to rename: no file under the old name, or the same person under both names.
    case none
    case renamed(from: String, to: String)
    /// The new name has a file already, so both are left as they are.
    case kept(old: String, new: String)
    case failed(String)
}

/// Newest first, and by name among files changed at the same moment.
private func newestFirst(_ a: NotesFile, _ b: NotesFile) -> Bool {
    a.modified != b.modified ? (a.modified ?? .distantPast) > (b.modified ?? .distantPast) : a.name < b.name
}

/// A person's notes kept beside their file because it changed while they were typed ("… (your version).md").
private let setAsideName = #" \(your version( \d+)?\)\.md$"#

public struct PeopleNotes: Sendable {
    public let root: URL

    public init(root: URL) { self.root = root }

    /// Where the notes are. On the Mac's usual disk, which doesn't tell capitals apart, it's also a
    /// "people" folder made with those.
    public var folder: URL { root.appendingPathComponent(peopleFolder, isDirectory: true) }

    /// A file read and written back, or renamed, holds the lock a meeting's files are changed under
    /// (Meetings.changingFiles): one change at a time in Oatcake, and a script can take it too.
    private func changing<T>(_ body: () throws -> T) throws -> T { try Meetings(root: root).changingFiles(body) }

    /**
     * Whether notes are kept. Not while a People folder at the top of the Meetings folder, whatever
     * its capitals, holds a meeting at any depth or is one, by the rules the tree finds meetings by
     * (a folder with meeting.json; hidden names and links out of the Meetings folder passed over).
     */
    public func state() -> PeopleNotesState {
        guard FileManager.default.isDirectory(root) else { return .noMeetingsFolder }
        // Each top-level name that's the People folder's: two of them only on a disk that tells capitals apart.
        let named = ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).filter(isPeopleFolder).sorted()
        if let held = named.first(where: { holdsMeetings($0) }) { return .heldByMeetings(held) }
        return .on
    }

    private func holdsMeetings(_ rel: String, depth: Int = 0) -> Bool {
        guard depth < 64, let dir = try? resolveInside(root, rel), FileManager.default.isDirectory(dir) else { return false }
        if let meta = fileInside(root, dir, "meeting.json"), FileStamp(meta) != nil { return true }
        let entries = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return entries.contains { FileManager.default.isDirectory($0) && holdsMeetings(rel + "/" + $0.lastPathComponent, depth: depth + 1) }
    }

    /// Every person's file, while notes are on.
    public func files() -> [NotesFile] {
        state() == .on ? listed() : []
    }

    /// A person's files, newest first: two when a sync has left a copy beside the first.
    public func files(for name: String) -> [NotesFile] {
        let key = notesKey(name)
        return files().filter { $0.key == key }.sorted(by: newestFirst)
    }

    /// The People folder's files, whether or not notes are on. Not a name starting with "." (but for
    /// iCloud's placeholder for one), nor a copy of typing kept beside a file, nor anything that isn't Markdown.
    private func listed() -> [NotesFile] {
        guard let dir = try? resolveInside(root, peopleFolder) else { return [] }
        var found: [String: NotesFile] = [:]
        for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] {
            var info = stat()
            guard lstat(dir.appendingPathComponent(name).path, &info) == 0 else { continue }
            let modified = Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9)
            if name.hasPrefix(".") {
                // iCloud's placeholder for a file it hasn't downloaded: the file it stands for, unreadable.
                guard name.hasSuffix(".icloud") else { continue }
                let inner = String(name.dropFirst().dropLast(".icloud".count))
                if isNotesName(inner), found[inner] == nil { found[inner] = file(inner, modified: modified, unreadable: true) }
                continue
            }
            guard isNotesName(name) else { continue }
            let readable = switch info.st_mode & S_IFMT {
            case S_IFREG: true
            // A link counts only when it leads to a file inside the Meetings folder.
            case S_IFLNK: fileInside(root, dir, name).map { !FileManager.default.isDirectory($0) && FileManager.default.exists($0) } ?? false
            default: false
            }
            found[name] = file(name, modified: modified, unreadable: !readable)
        }
        return Array(found.values)
    }

    private func isNotesName(_ name: String) -> Bool {
        name.lowercased().hasSuffix(".md") && !name.hasPrefix(".") && !String(name.dropLast(3)).trimmed.isEmpty
            && name.range(of: setAsideName, options: .regularExpression) == nil
    }

    private func file(_ name: String, modified: Date, unreadable: Bool) -> NotesFile {
        let stem = String(name.dropLast(3))
        return NotesFile(name: name, person: plainName(stem), key: notesKey(stem), modified: modified, unreadable: unreadable)
    }

    /// One of the People folder's files, by its name: never a path, or a hidden name.
    private func url(_ name: String) throws -> URL {
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains("\0") else {
            throw OatcakeError("That isn’t a file in the People folder")
        }
        return try resolveInside(root, peopleFolder + "/" + name)
    }

    /// A file's text: "" when it isn't there; an error when it's there and can't be read.
    public func read(_ file: NotesFile) throws -> String {
        guard !file.unreadable else { throw unreadable(file.name) }
        let dir = try resolveInside(root, peopleFolder)
        guard let found = fileInside(root, dir, file.name) else { throw unreadable(file.name) }
        return try readTextIfThere(found)
    }

    private func unreadable(_ name: String) -> OatcakeError {
        OatcakeError("“\(name)” can’t be read: it may be in iCloud and not on this Mac yet. Oatcake won’t save over it.")
    }

    /**
     * Makes a file for each of `names` (everyone with a page) who has none, holding only "## Notes", in
     * one pass, and the People folder when it isn't there. What's there is never written over: a file
     * for the same person under another spelling, one that can't be read, iCloud's placeholder for one,
     * or a folder of that name. Nothing is made while notes are off, or in a folder that can't be
     * written; a file that can't be made stops the pass.
     */
    public func make(for names: [String]) -> NotesMade {
        guard state() == .on else { return .off }
        let fm = FileManager.default
        if !fm.isDirectory(folder) {
            guard (try? fm.createDirectory(at: folder, withIntermediateDirectories: false)) != nil else { return .cannotWrite }
        }
        guard let dir = try? resolveInside(root, peopleFolder), access(dir.path, W_OK) == 0 else { return .cannotWrite }
        var taken = Set(listed().map(\.key))
        var made: [String] = []
        for name in names where isAPerson(name) {
            let stem = notesFileStem(name)
            guard !stem.isEmpty, taken.insert(personKey(stem)).inserted else { continue }
            switch create(dir.appendingPathComponent(stem + ".md"), newNotes) {
            case .made: made.append(stem + ".md")
            case .there: continue
            case .failed: return made.isEmpty ? .cannotWrite : .made(made)
            }
        }
        return .made(made)
    }

    private enum Created { case made, there, failed }

    /// Writes `text` to a new file at `url`, whole, and only if nothing is there: written beside it under
    /// a name starting with ".", handed to the disk, then moved into place unless something has taken
    /// that name meanwhile (renamex_np's RENAME_EXCL), so nothing is ever written over.
    private func create(_ url: URL, _ text: String) -> Created {
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString.prefix(12)).tmp")
        let fd = open(tmp.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o644)
        guard fd >= 0 else { return .failed }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: Data(text.utf8))
            try handle.synchronize()
            try handle.close()
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            return .failed
        }
        guard renamex_np(tmp.path, url.path, UInt32(RENAME_EXCL)) == 0 else {
            let there = errno == EEXIST
            try? FileManager.default.removeItem(at: tmp)
            return there ? .there : .failed
        }
        return .made
    }

    /// The People folder, made if it isn't there: for typing saved after it was deleted.
    private func ensureFolder() throws {
        guard state() == .on else {
            throw OatcakeError("Notes are off while the People folder in your Meetings folder holds meetings: rename that folder to keep notes.")
        }
        if !FileManager.default.isDirectory(folder) { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false) }
    }

    /**
     * Saves typing into a person's file, but only over the file as it was when `loaded` was read from
     * it: none, or the one Oatcake makes in its place, counts as the same as "". If it has changed
     * since (in Finder, another editor, a sync), nothing is written and this returns false. One that's
     * there and can't be read, or iCloud's placeholder for one, throws, and isn't written over.
     */
    public func write(_ name: String, _ text: String, ifUnchangedFrom loaded: String) throws -> Bool {
        let target = try url(name)
        return try changing {
            try ensureFolder()
            if listed().contains(where: { $0.name == name && $0.unreadable }) { throw unreadable(name) }
            let now = try fileInside(root, target.deletingLastPathComponent(), name).map(readTextIfThere) ?? ""
            guard now == loaded || (loaded.isEmpty && now == newNotes) else { return false }
            if text != now { try writeAtomic(target, text) }
            return true
        }
    }

    /// Keeps typing whose file had changed beside it: "Jane Smith.md" goes to "Jane Smith (your
    /// version).md", or "… 2" and on if that's taken. Returns the name. Never written over either.
    public func setAside(_ name: String, _ text: String) throws -> String {
        let target = try url(name)
        let stem = String(name.dropLast(3))
        return try changing {
            try ensureFolder()
            let couldnt = OatcakeError("Couldn’t keep what you typed beside “\(name)” in the People folder")
            for n in 1...1_000 {
                let aside = fittingName(stem, then: " (your version\(n > 1 ? " \(n)" : "")).md")
                switch create(target.deletingLastPathComponent().appendingPathComponent(aside), text) {
                case .made: return aside
                case .there: continue
                case .failed: throw couldnt
                }
            }
            throw couldnt
        }
    }

    /**
     * A voice renamed on the People page ("John" to "John Smith") takes its person's file with it:
     * the one named for them, not a copy with a note in brackets. When the new name has notes already,
     * in any of its files, or a file of theirs can't be read, both are left as they are. Its files
     * with nothing written in them (notesAreEmpty), as everyone with a page has, give way: they're
     * read again under the lock and removed, and the file renamed in their place. A new name that's
     * the same person (capitals, accents, a note in brackets) leaves the file where it is, and so does
     * an old name with nothing written in its file, which has nothing to carry over.
     */
    public func rename(_ old: String, to new: String) -> NotesRenamed {
        let from = notesKey(old), to = notesKey(new)
        guard !from.isEmpty, !to.isEmpty, from != to, state() == .on, let dir = try? resolveInside(root, peopleFolder) else { return .none }
        let renamed = try? changing { () -> NotesRenamed in
            let all = listed()
            guard let file = all.filter({ $0.key == from && !$0.unreadable && $0.person == String($0.name.dropLast(3)) }).sorted(by: newestFirst).first,
                  let text = try? read(file), !notesAreEmpty(text) else {
                return .none
            }
            let theirs = all.filter { $0.key == to }.sorted(by: newestFirst)
            if let written = theirs.first(where: { there in (try? read(there)).map(notesAreEmpty) != true }) {
                return .kept(old: file.name, new: written.name)
            }
            for there in theirs {
                guard (try? FileManager.default.removeItem(at: dir.appendingPathComponent(there.name))) != nil else {
                    return .failed("Couldn’t make way for “\(file.name)” in the People folder: “\(there.name)” couldn’t be removed.")
                }
            }
            let target = notesFileStem(new) + ".md"
            guard renamex_np(dir.appendingPathComponent(file.name).path, dir.appendingPathComponent(target).path, UInt32(RENAME_EXCL)) == 0 else {
                if errno == EEXIST { return .kept(old: file.name, new: target) }
                return .failed("Couldn’t rename “\(file.name)” in the People folder: \(String(cString: strerror(errno)))")
            }
            return .renamed(from: file.name, to: target)
        }
        return renamed ?? NotesRenamed.none
    }
}

/// People's notes typed on their page and not written yet, by the Meetings folder they were typed in
/// and file name in its People folder. The app keeps them, not the page, so quitting writes them too
/// (as MeetingEdits does a meeting's).
public struct PeopleNoteEdits: Equatable, Sendable {
    public struct Key: Hashable, Sendable {
        /// The Meetings folder it was typed in, by its path.
        public var root: String
        /// Its file in that folder's People folder: "Jane Smith.md".
        public var file: String
    }

    public struct Edit: Equatable, Sendable {
        public var text: String
        /// The file as it was before this was typed: it's only written over while it's still that.
        public var loaded: String
        /// The last try at writing it failed.
        public var failed = false
    }

    /// How saving went for an edit that wasn't simply written, by its file's name.
    public enum Outcome: Equatable, Sendable {
        /// Its file had changed since it was read, so the edit went beside it under this name instead.
        case setAside(String, String)
        /// It couldn't be written (why is given), and is still waiting.
        case failed(String, String)
    }

    public private(set) var waiting: [Key: Edit] = [:]

    public init() {}

    private static func key(_ file: String, _ root: URL) -> Key { Key(root: root.standardizedFileURL.path, file: file) }

    /// What's typed into a file in the Meetings folder at `root` now. `before` is the text it showed
    /// until this: what's on disk, unless an edit to it was waiting already (then that edit's `loaded` stays).
    public mutating func typed(_ text: String, in file: String, before: String, under root: URL) {
        let key = Self.key(file, root)
        if waiting[key] == nil {
            waiting[key] = Edit(text: text, loaded: before)
        } else {
            waiting[key]?.text = text
        }
    }

    /// What's waiting to be written to a file of the Meetings folder at `root`: none typed in another.
    public func text(in file: String, under root: URL) -> String? { waiting[Self.key(file, root)]?.text }

    public func isWaiting(under root: URL) -> Bool {
        let root = root.standardizedFileURL.path
        return waiting.keys.contains { $0.root == root }
    }

    /// Some edit couldn't be written the last time it was tried, in any Meetings folder: one typed in a
    /// folder no longer chosen waits for it, and quitting would lose it.
    public var hasFailed: Bool { waiting.values.contains(where: \.failed) }

    /// Some edit typed in the Meetings folder at `root` couldn't be written the last time it was tried.
    public func hasFailed(under root: URL) -> Bool {
        let root = root.standardizedFileURL.path
        return waiting.contains { $0.key.root == root && $0.value.failed }
    }

    /**
     * Writes what's waiting in the Meetings folder `notes` is for: none typed in another, which waits
     * until that's chosen again. Whatever is written stops waiting, and so does an edit whose file has
     * changed since it was read: that goes beside it (PeopleNotes.setAside). One that can't be written
     * waits, marked as failed.
     */
    @discardableResult
    public mutating func save(to notes: PeopleNotes) -> [Outcome] {
        let root = notes.root.standardizedFileURL.path
        var outcomes: [Outcome] = []
        for (key, edit) in waiting.sorted(by: { $0.key.file < $1.key.file }) where key.root == root {
            do {
                if try !notes.write(key.file, edit.text, ifUnchangedFrom: edit.loaded) {
                    outcomes.append(.setAside(key.file, try notes.setAside(key.file, edit.text)))
                }
                waiting.removeValue(forKey: key)
            } catch {
                if waiting[key]?.failed != true { logFailure(.files, "Saving what was typed in a person's notes", error) }
                waiting[key]?.failed = true
                outcomes.append(.failed(key.file, error.localizedDescription))
            }
        }
        return outcomes
    }
}

// MARK: - What the model is given

/**
 * The most of the model's room people's notes are given, in tokens, for a model that can be given
 * `window` tokens at once: a fifth of what Ask gives the other meetings it finds (otherMeetingsTokens),
 * so 1,200 to 2,000. Ask has it on top of those meetings, and a brief on top of its own.
 */
func peopleNotesTokens(_ window: Int) -> Int { otherMeetingsTokens(window) / 5 }

/**
 * The room Ask keeps for people's notes, out of `left` and no more than `cap`: what the notes written
 * so far come to with `heading` and each one's title, and none while nothing is written. Everyone has
 * a file and most hold only their heading, so keeping the whole share every time would ask the model
 * for a bigger window for nothing.
 */
func askNotesRoom(_ notes: PeopleNotes, cap: Int, left: Int, heading: String) -> Int {
    let written = notes.files().filter { !$0.unreadable }.reduce(0) { sum, file in
        guard let text = try? notes.read(file), !notesAreEmpty(text) else { return sum }
        return sum + LocalModels.tokens(in: "Notes on \(file.person) (\(file.name))\n\(text)")
    }
    guard written > 0 else { return 0 }
    return max(0, min(cap, left, written + LocalModels.tokens(in: heading)))
}

/// Whether `text` names `person`: their whole name, as words, whatever its capitals and accents.
private func names(_ text: String, _ person: String) -> Bool {
    let words = { (text: String) in foldedForSearch(text).split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") }
    let wanted = words(person)
    return !wanted.isEmpty && (" " + words(text) + " ").contains(" " + wanted + " ")
}

/**
 * People's notes as the model is given them, after the meetings: those of anyone `question` names,
 * then those of `people` (who were in the meetings it reads, or are invited to the call) in the order
 * given, but for yours (`me`), which every meeting would bring. Each person's files are given newest
 * first, under their name. A file with nothing in it but headings (notesAreEmpty), or that can't be
 * read, gives nothing. They share `tokens` equally, each cut after a whole line where it's over its
 * share (fitted). nil when there's nothing to give: no notes, or notes are off.
 */
func givenNotes(_ notes: PeopleNotes, about people: [String], question: String = "", me: String, heading: String, tokens: Int) -> String? {
    guard tokens > 0 else { return nil }
    let files = notes.files().filter { !$0.unreadable }
    guard !files.isEmpty else { return nil }
    let mine = notesKey(me.trimmed.isEmpty ? "Me" : me)
    var keys: [String] = []
    let named = question.isEmpty ? [] : files.sorted { $0.name < $1.name }.filter { names(question, $0.person) }.map(\.key)
    let met = people.filter { isAPerson($0) }.map(notesKey).filter { $0 != mine }
    for key in named + met where !key.isEmpty && !keys.contains(key) {
        keys.append(key)
    }
    var sections: [GivenSection] = []
    for key in keys {
        let theirs = files.filter { $0.key == key }.sorted(by: newestFirst)
        let written = theirs.compactMap { file in (try? notes.read(file)).flatMap { notesAreEmpty($0) ? nil : (file, $0) } }
        for (file, text) in written {
            let title = "Notes on \(theirs[0].person)" + (written.count > 1 ? " (\(file.name))" : "")
            if let section = GivenSection.notes(title, text) { sections.append(section) }
        }
    }
    guard !sections.isEmpty else { return nil }
    return fitted(heading, sections, bytes: LocalModels.bytes(forTokens: tokens))
}
