import Foundation
import Darwin

/// The MCP view exposes only the saved meeting documents, never recordings or app settings.
// Sendable by its lock: the rest never changes, and `folded` and `foldedBytes` are only touched inside `lock`.
final class MeetingMCP: @unchecked Sendable {
    private let fd: Int32
    private let configuredPath: String
    let identity: MCPServer.RootIdentity
    private static let files = ["summary", "transcript", "notes", "todo"]
    private let lock = NSLock()
    /// Each meeting document as search_meetings looks through it, folded, by its path in the folder:
    /// read again only when its file changes (FileStamp), as the window's search keeps them, rather than
    /// every file being read and folded for every search. Kept for as long as the server runs, which is
    /// as long as the app that started it keeps it, and up to searchCacheLimit bytes, counted in `foldedBytes`.
    private var folded: [String: (stamp: FileStamp, text: String)] = [:]
    private var foldedBytes = 0
    /// What `list_todos` says with Collect to-dos off, rather than an empty list that reads as "none to do".
    static let todosOff = "To-dos are turned off in Oatcake’s Settings › To-dos (“Collect to-dos”)."

    init(root: URL, approved: MCPServer.RootIdentity?) throws {
        let configuredPath = root.standardizedFileURL.path
        let fd = open(configuredPath, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        var identity = stat()
        guard fd >= 0, fstat(fd, &identity) == 0 else {
            if fd >= 0 { close(fd) }
            throw OatcakeError("Can’t read the Meetings folder. Choose an accessible folder in Storage.")
        }
        let opened = MCPServer.RootIdentity(identity)
        guard approved == nil || approved == opened else {
            close(fd)
            throw OatcakeError("The Meetings folder has changed. Check the folder in Storage, then turn MCP off and on again.")
        }
        self.fd = fd
        self.configuredPath = configuredPath
        self.identity = opened
    }

    deinit { if fd >= 0 { close(fd) } }

    /// Whether this is the folder the settings name, as it was approved.
    func serves(_ root: URL, approved: MCPServer.RootIdentity) -> Bool {
        root.standardizedFileURL.path == configuredPath && approved == identity
    }

    func rootStillSelected() -> Bool {
        var current = stat()
        return lstat(configuredPath, &current) == 0 && current.st_mode & S_IFMT == S_IFDIR && MCPServer.RootIdentity(current) == identity
    }

    /// A tool's result, or nil for input that names nothing that can be read. With `todos` off
    /// (Collect to-dos), to-dos are left out of what's read and searched, as the window leaves them
    /// out; `list_todos` isn't asked for at all (the server answers that itself).
    func call(_ name: String, _ args: [String: Any], todos collected: Bool = true) -> [String: Any]? {
        if name == "read_meeting" {
            guard let path = args["path"] as? String else { return nil }
            return atMeeting(fd, Array(path.utf8.split(separator: 47, omittingEmptySubsequences: false))[...]) { dir in
                guard file(dir, "meeting.json") != nil else { return nil }
                return ["path": path, "documents": documents(dir, todos: collected)]
            }
        }
        let words = (args["query"] as? String ?? "").folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).split(whereSeparator: \.isWhitespace)
        guard ["browse_meetings", "search_meetings", "list_todos"].contains(name), name != "search_meetings" || !words.isEmpty else { return nil }
        var folders: [String] = [], meetings: [[String: Any]] = [], todos: [[String: Any]] = []
        // The meetings found this time: what's kept for any other has gone (renamed, moved, deleted).
        var seen = Set<String>()
        // How many meetings the walk has met, for the People folder (below).
        var met = 0
        func appendTodos(_ dir: Int32, _ path: String, _ title: String) {
            for item in parseTodos(string(dir, "todo.md") ?? "") {
                todos.append(["path": path, "title": title, "text": item.text, "done": item.done,
                              "owner": item.owner, "due": item.due])
            }
        }
        func walk(_ dir: Int32, _ path: String, _ depth: Int) {
            guard depth < 128 else { return }
            // A fresh open has its own directory cursor; dup would share it with the pinned root.
            let cursor = openat(dir, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
            guard cursor >= 0 else { return }
            guard let stream = fdopendir(cursor) else { close(cursor); return }
            defer { closedir(stream) }
            var names: [String] = []
            while let entry = readdir(stream) {
                let name = withUnsafeBytes(of: entry.pointee.d_name) { bytes in
                    String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
                }
                if !name.isEmpty, !name.hasPrefix(".") { names.append(name) }
            }
            for namePart in names.sorted() {
                let child = openat(dir, namePart, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
                guard child >= 0 else { continue }
                defer { close(child) }
                let next = path.isEmpty ? namePart : path + "/" + namePart
                if let meta = file(child, "meeting.json") {
                    met += 1
                    let decoded = try? JSONDecoder().decode(MeetingMeta.self, from: meta)
                    let title = meetingTitle(decoded?.title, folder: namePart)
                    if name == "list_todos" { appendTodos(child, next, title); continue }
                    if name == "search_meetings" {
                        seen.insert(next)
                        // Each word is in the path, the title or a document: none has a space or a line
                        // break in it, so none is found across two, as none was when they were joined.
                        let head = [next, title].joined(separator: "\n").folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                        let missing = words.filter { !head.contains($0) }
                        if !missing.isEmpty {
                            let texts = searchable(child, next, todos: collected)
                            guard missing.allSatisfy({ word in texts.contains { $0.contains(word) } }) else { continue }
                        }
                    }
                    var result: [String: Any] = ["path": next, "title": title]
                    result["startedAt"] = decoded?.startedAt
                    // As the window shows them; a meeting with none has no key, as in meeting.json.
                    let tags = keptTags(decoded?.tags)
                    if !tags.isEmpty { result["tags"] = tags }
                    result["category"] = keptCategory(decoded?.category)
                    meetings.append(result)
                } else {
                    let (listed, metBefore) = (folders.count, met)
                    folders.append(next)
                    walk(child, next, depth + 1)
                    // The People folder, where people's notes are kept, isn't one of meetings: left out
                    // unless it holds some, as the window's tree leaves it out (PeopleNotes).
                    if depth == 0, isPeopleFolder(namePart), met == metBefore { folders.removeSubrange(listed...) }
                }
            }
        }
        if name == "list_todos" { appendTodos(fd, "", "To-dos") }
        walk(fd, "", 0)
        if name == "search_meetings" {
            lock.withLock {
                folded = folded.filter { seen.contains(($0.key as NSString).deletingLastPathComponent) }
                foldedBytes = folded.values.reduce(0) { $0 + $1.text.utf8.count }
            }
        }
        switch name {
        case "list_todos": return ["todos": todos]
        case "search_meetings": return ["meetings": meetings]
        default: return ["folders": folders, "meetings": meetings]
        }
    }

    /// Whether `path` names a saved meeting, by the same rules as `read_meeting`: inside the folder,
    /// nothing hidden, nothing past a meeting, nothing through a link.
    func isMeeting(_ path: String) -> Bool {
        atMeeting(fd, Array(path.utf8.split(separator: 47, omittingEmptySubsequences: false))[...]) { dir in
            file(dir, "meeting.json") != nil ? true : nil
        } ?? false
    }

    private func atMeeting<T>(_ dir: Int32, _ path: ArraySlice<Substring.UTF8View>, _ body: (Int32) -> T?) -> T? {
        guard let part = path.first else { return body(dir) }
        guard !part.isEmpty, part.first != 46, path.count <= 128, !part.contains(0), !part.contains(47) else { return nil }
        let child = openat(dir, String(decoding: part, as: UTF8.self), O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard child >= 0 else { return nil }
        defer { close(child) }
        if path.count > 1, file(child, "meeting.json") != nil { return nil }
        return atMeeting(child, path.dropFirst(), body)
    }

    /// A meeting's documents. The summary comes without its "Your notes" section: the notes are a
    /// document of their own, and are given once.
    private func documents(_ dir: Int32, todos: Bool) -> [String: String] {
        Dictionary(uniqueKeysWithValues: Self.files.filter { todos || $0 != "todo" }.compactMap { name in
            string(dir, name + ".md").map { (name, name == "summary" ? withoutYourNotes($0) : $0) }
        })
    }

    /// A meeting's documents (those `documents` gives) as search_meetings looks through them: folded,
    /// and kept until their file changes. `path` is the meeting's.
    private func searchable(_ dir: Int32, _ path: String, todos: Bool) -> [String] {
        Self.files.filter { todos || $0 != "todo" }.compactMap { name in
            let key = path + "/" + name
            // As `file` reads it: a file of its own, not a link or anything else.
            var info = stat()
            guard fstatat(dir, name + ".md", &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_mode & S_IFMT == S_IFREG else {
                lock.withLock { foldedBytes -= folded.removeValue(forKey: key)?.text.utf8.count ?? 0 }
                return nil
            }
            let stamp = FileStamp(info)
            if let kept = lock.withLock({ folded[key] }), kept.stamp == stamp { return kept.text }
            // Not kept when it can't be read: being let read again needn't change it.
            guard let text = string(dir, name + ".md") else { return nil }
            var searched = (name == "summary" ? withoutYourNotes(text) : text).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            searched.makeContiguousUTF8()
            lock.withLock {
                foldedBytes -= folded.removeValue(forKey: key)?.text.utf8.count ?? 0
                if foldedBytes + searched.utf8.count <= searchCacheLimit {
                    folded[key] = (stamp, searched)
                    foldedBytes += searched.utf8.count
                }
            }
            return searched
        }
    }

    private func string(_ dir: Int32, _ name: String) -> String? {
        file(dir, name).map { String(decoding: $0, as: UTF8.self) }
    }

    // Resolve relative to an already-open directory, and never follow symlinks even if a file is replaced during a request.
    private func file(_ dir: Int32, _ name: String) -> Data? {
        let fd = openat(dir, name, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        return try? handle.readToEnd() ?? Data()
    }
}
