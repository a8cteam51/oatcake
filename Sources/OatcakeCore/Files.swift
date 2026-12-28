import Foundation

/// Where Oatcake keeps its own data. Meetings live wherever Settings › Meetings folder says.
public enum Paths {
    /// OATCAKE_DATA_DIR points a development copy at another folder, so it leaves your own data alone.
    public static let data = ProcessInfo.processInfo.environment["OATCAKE_DATA_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? usual
    /// Where that is without it: the installed app's own data.
    public static let usual = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Oatcake", isDirectory: true)
    public static let models = data.appendingPathComponent("models", isDirectory: true)
    public static let recordings = data.appendingPathComponent("recordings", isDirectory: true)
    public static let voiceprints = data.appendingPathComponent("voiceprints.json")
    /// The pairs of people Find Duplicates isn't to list again (CheckedDuplicates).
    public static let checkedDuplicates = data.appendingPathComponent("checked-duplicates.json")
    /// Photos and public profiles from Gravatar for the people with an email address (gravatarPeople), while
    /// Settings › People has Gravatar turned on (AvatarCache).
    public static let avatars = data.appendingPathComponent("avatars", isDirectory: true)
    public static let config = data.appendingPathComponent("config.json")
    public static let prep = data.appendingPathComponent("prep.json")
    /// Which call reminders have gone out (SentReminders).
    public static let reminders = data.appendingPathComponent("reminders.json")
    /// Which meetings' to-dos are still to go to the Reminders app (WaitingMeetings).
    public static let todoReminders = data.appendingPathComponent("todo-reminders.json")
    /// Which meetings' script or Shortcut is still to run (WaitingMeetings, AfterSave.swift).
    public static let afterSave = data.appendingPathComponent("after-save.json")
    /// What that script or Shortcut printed each time it ran, and how it ended.
    public static let afterSaveLog = data.appendingPathComponent("after-save.log")
    /// Which parts carried on still have their summary and to-dos to be written (WaitingMeetings, CarryOn.swift).
    public static let carriedOnSummaries = data.appendingPathComponent("carried-on.json")
    /// The calendar's private address (Secrets). Not "secrets.json": that's the Electron version's file.
    public static let secretFile = data.appendingPathComponent("private.json")
    public static let updateLog = data.appendingPathComponent("update.log")
    /// What search by meaning has worked out from each meeting's summary and transcript (MeaningIndex).
    public static let meaningIndex = data.appendingPathComponent("meaning-index.bin")
}

public struct OatcakeError: LocalizedError, Equatable {
    public let message: String
    /// The error behind it, for the Mac's log (logFailure), which is never given the message.
    let cause: (any Error)?
    public init(_ message: String, cause: (any Error)? = nil) {
        self.message = message
        self.cause = cause
    }
    public var errorDescription: String? { message }
    public static func == (a: Self, b: Self) -> Bool { a.message == b.message }
}

/// What a system call that has just failed says went wrong (errno).
func posixError(_ code: Int32) -> NSError { NSError(domain: NSPOSIXErrorDomain, code: Int(code)) }

extension FileManager {
    func exists(_ url: URL) -> Bool { fileExists(atPath: url.path) }

    func isDirectory(_ url: URL) -> Bool {
        var dir: ObjCBool = false
        return fileExists(atPath: url.path, isDirectory: &dir) && dir.boolValue
    }
}

/**
 * Replaces a file in one step: readers never see it half-written, and a crash mid-write leaves the
 * old file. The temporary file gets a random name and must not already exist, so a symlink planted
 * next to the target (say, in a synced Meetings folder) can't redirect the write elsewhere.
 * The new file's contents are handed to the disk (fsync) before it takes the old one's place, so a
 * crash just after can't leave the file there but empty; that costs about a hundredth of a
 * millisecond a write. A power cut can still lose what the drive's own cache holds: F_FULLFSYNC
 * would wait for that too, but costs about 4 ms a write, and isn't asked for.
 */
public func writeAtomic(_ url: URL, _ data: Data, permissions: Int? = nil) throws {
    let tmp = url.deletingLastPathComponent()
        .appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString.prefix(12)).tmp")
    let fd = open(tmp.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode_t(permissions ?? 0o644))
    let why = errno
    guard fd >= 0 else { throw OatcakeError("Couldn't write \(url.lastPathComponent): \(String(cString: strerror(why)))", cause: posixError(why)) }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    do {
        try handle.write(contentsOf: data)
        try handle.synchronize()
        try handle.close()
        guard rename(tmp.path, url.path) == 0 else {
            let why = errno
            throw OatcakeError("Couldn't save \(url.lastPathComponent): \(String(cString: strerror(why)))", cause: posixError(why))
        }
    } catch {
        try? FileManager.default.removeItem(at: tmp)
        throw error
    }
}

public func writeAtomic(_ url: URL, _ text: String, permissions: Int? = nil) throws {
    try writeAtomic(url, Data(text.utf8), permissions: permissions)
}

/**
 * Runs `body` holding an advisory lock (flock) on `folder` itself, so that Oatcake and its MCP server
 * (`Oatcake --mcp`, another process) can't interleave reading a file there and writing it back. The
 * folder is locked rather than a lock file, so none is left in it, and a test copy with a data folder
 * of its own still meets the installed server at the Meetings folder they share. A lock that can't be
 * had (a volume without locks, or a process that's stuck holding it for two or three seconds) lets the
 * change go ahead without it, as before there was one: a save isn't failed for want of it. `tries` is
 * how many times it's tried for, a little over a millisecond apart.
 */
func holdingFolderLock<T>(_ folder: URL, tries: Int = 2_000, _ body: () throws -> T) rethrows -> T {
    let fd = open(folder.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    guard fd >= 0 else { return try body() }
    // Closing lets go of the lock.
    defer { close(fd) }
    var waited = 0
    // Polled rather than waited on, so a stuck holder costs two or three seconds and no more (2,000
    // sleeps of a millisecond, each of which takes a little longer: 2.5 seconds in all on an idle
    // Mac). Changes hold it for a millisecond or so.
    while flock(fd, LOCK_EX | LOCK_NB) != 0 {
        guard errno == EWOULDBLOCK || errno == EINTR, waited < tries else { break }
        usleep(1_000)
        waited += 1
    }
    return try body()
}

/// Resolves a path relative to `root`, refusing anything that escapes it, as written or through a
/// symbolic link: a link inside `root` counts only if it leads somewhere inside `root` too.
public func resolveInside(_ root: URL, _ rel: String) throws -> URL {
    let base = root.standardizedFileURL
    let full = (rel.isEmpty ? base : base.appendingPathComponent(rel)).standardizedFileURL
    let outside = OatcakeError("Path is outside the Meetings folder: \(rel)")
    guard full.path == base.path || full.path.hasPrefix(base.path + "/") else { throw outside }
    // Only links below `root` need following: without one, a path is where it says (`root` itself
    // may be a link; it's the folder you chose). This runs for every meeting each time the tree is
    // read, so it's an lstat for each part, and `root` is resolved only once a link turns up.
    var realRoot: String?
    var path = base.path
    var info = stat()
    for part in full.path.dropFirst(base.path.count).split(separator: "/") {
        path += "/" + part
        // Nothing there (yet): nothing further along to follow.
        guard lstat(path, &info) == 0 else { break }
        guard info.st_mode & S_IFMT == S_IFLNK else { continue }
        guard leadsInside(path, base.path, &realRoot) else { throw outside }
    }
    return full
}

/// `name` in `folder` (a folder `resolveInside` gave for `root`), or nil when it's a link that leads
/// out of `root`: a meeting's own files are held to the same rule as its folder. Only the file
/// itself needs looking at, as its folder has been already.
public func fileInside(_ root: URL, _ folder: URL, _ name: String) -> URL? {
    let file = folder.appendingPathComponent(name)
    var info = stat()
    var realRoot: String?
    guard lstat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFLNK else { return file }
    return leadsInside(file.path, root.standardizedFileURL.path, &realRoot) ? file : nil
}

/// Whether the link at `path` leads to `root` or somewhere inside it. `realRoot` is `root` with its
/// own links followed, worked out the first time it's needed. A link that leads nowhere, or round in
/// a loop, leads nowhere inside either.
private func leadsInside(_ path: String, _ root: String, _ realRoot: inout String?) -> Bool {
    realRoot = realRoot ?? realPath(root)
    guard let realRoot, let target = realPath(path) else { return false }
    return target == realRoot || target.hasPrefix(realRoot + "/")
}

/// The path with every link in it followed, or nil when one can't be.
private func realPath(_ path: String) -> String? {
    guard let resolved = realpath(path, nil) else { return nil }
    defer { free(resolved) }
    return String(cString: resolved)
}

/// The path of `url` relative to `root` ("" for root itself).
func relativePath(_ url: URL, to root: URL) -> String {
    let base = root.standardizedFileURL.path
    let path = url.standardizedFileURL.path
    if path == base { return "" }
    return path.hasPrefix(base + "/") ? String(path.dropFirst(base.count + 1)) : path
}

// MARK: - JSON

let jsonEncoder: JSONEncoder = {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return encoder
}()

public func readJSON<T: Decodable>(_ type: T.Type, _ url: URL) throws -> T {
    try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
}

/// nil when the file is missing or can't be read as T.
public func tryJSON<T: Decodable>(_ type: T.Type, _ url: URL) -> T? {
    try? readJSON(type, url)
}

/**
 * What one of Oatcake's own files in its data folder holds, or nil when there's no file there. One
 * that's there and can't be read as T (damaged, or changed by hand) throws, saying so: taken for an
 * empty one, it would be written back without what it held the next time it's changed.
 */
func readJSONIfThere<T: Decodable>(_ type: T.Type, _ url: URL) throws -> T? {
    let data: Data
    do {
        data = try Data(contentsOf: url)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
        return nil
    } catch {
        throw unreadableDataFile(url, error)
    }
    do {
        return try JSONDecoder().decode(T.self, from: data)
    } catch {
        throw unreadableDataFile(url, error)
    }
}

func unreadableDataFile(_ url: URL, _ cause: (any Error)? = nil) -> OatcakeError {
    OatcakeError("Oatcake couldn’t read \(url.lastPathComponent), in its data folder, so it has left it as it is. Fix the file, or move it out of that folder to start afresh.", cause: cause)
}

public func encodeJSON<T: Encodable>(_ value: T) throws -> String {
    String(decoding: try jsonEncoder.encode(value), as: UTF8.self)
}

/// A file's text for showing: "" when it isn't there, and when it can't be read. Anything that writes
/// the file, or another, from what it read uses readTextIfThere.
public func readText(_ url: URL) -> String {
    orLog(.files, "Reading a file to show", once: true) { try readTextIfThere(url) } ?? ""
}

/**
 * A file's text, "" when it isn't there. One that's there and can't be read (its permissions, a disk
 * error, an iCloud file that can't be downloaded) throws, saying so: taken for an empty file, it would
 * be written over with what was made from nothing.
 */
public func readTextIfThere(_ url: URL) throws -> String {
    let data: Data
    do {
        data = try Data(contentsOf: url)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
        return ""
    } catch {
        throw OatcakeError("Couldn’t read \(url.lastPathComponent), so Oatcake stopped rather than write without it. \(error.localizedDescription)", cause: error)
    }
    // A stray byte from another editor doesn't make the whole file read as empty (and then get saved over).
    return String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
}

/// Runs `work`, which reads files, on a thread of its own: a read that waits for the disk would
/// hold up one of the few threads Swift's tasks share. At `priority`: work someone is waiting for
/// unless said otherwise, and less for work done in the background, which then gives way to it.
public func offTaskThreads<T: Sendable>(priority: DispatchQoS.QoSClass = .userInitiated, _ work: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: priority).async { continuation.resume(returning: work()) }
    }
}

/// `offTaskThreads` for work that stops part-way when the task waiting for it is cancelled: a model
/// read, 20 GB and more of it, or a search that newer words have overtaken. On a thread of its own
/// there's no task to ask, so `work` is told by `stopped`, as `Task.isCancelled` would tell it in the
/// task. It throws what `work` throws, so work that can't throw is waited for without `try`.
public func offTaskThreads<T: Sendable, E: Error>(stoppable work: @escaping @Sendable (_ stopped: @escaping @Sendable () -> Bool) throws(E) -> T) async throws(E) -> T {
    let cancelled = Locked(false)
    // Unwrapped here rather than in the handler, which would throw any error rather than `work`'s.
    let result = await withTaskCancellationHandler {
        await offTaskThreads { Result { () throws(E) -> T in try work { cancelled.value } } }
    } onCancel: {
        cancelled.value = true
    }
    return try result.get()
}

/// Keeps a file that can't be read beside itself ("config.unreadable.json") before a new one takes
/// its place. Returns where it went, or nil when no copy could be made: one that can't be read at
/// all (its permissions, a disk fault) can't be copied either.
@discardableResult
func keepUnreadable(_ file: URL) -> URL? {
    let kept = file.deletingPathExtension().appendingPathExtension("unreadable").appendingPathExtension(file.pathExtension)
    // The same unreadable file is met again every time it's read, until something replaces it: it's kept once.
    if let before = try? Data(contentsOf: kept), let now = try? Data(contentsOf: file), before == now { return kept }
    // Copied beside it and then renamed over the earlier kept copy, so a copy that fails loses neither.
    let arriving = kept.appendingPathExtension("arriving")
    try? FileManager.default.removeItem(at: arriving)
    guard orLog(.files, "Keeping a copy of a file that can't be read", once: true, { try FileManager.default.copyItem(at: file, to: arriving) }) != nil else { return nil }
    guard rename(arriving.path, kept.path) == 0 else {
        try? FileManager.default.removeItem(at: arriving)
        return nil
    }
    return kept
}

extension String {
    /// Whitespace and newlines trimmed from both ends.
    public var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    /// As much of the start as fits in `bytes` of UTF-8, back to a whole character: a budget kept in
    /// bytes (as the model's tokens are counted) and cut in characters is three times over in
    /// Chinese or Japanese, where a character is three bytes.
    func prefix(utf8 bytes: Int) -> String {
        guard utf8.count > bytes else { return self }
        var end = startIndex
        var used = 0
        for index in indices {
            let size = utf8.distance(from: index, to: self.index(after: index))
            guard used + size <= bytes else { break }
            used += size
            end = self.index(after: index)
        }
        return String(self[..<end])
    }
}

// MARK: - Dates

/// Dates in folder names, to-dos and the windows are Gregorian, whatever calendar the Mac is set to
/// (a Buddhist or Japanese calendar counts years differently, and some have a thirteenth month).
public var gregorian: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    return calendar
}

/// The ISO 8601 formatters, for use from any thread: ISO8601DateFormatter isn't marked as safe to
/// share, so they're used one call at a time, behind a lock. (Date's own ISO 8601 format style
/// would need no lock, but it cuts the milliseconds short where this rounds them, so times already
/// written would read back a millisecond out.)
private final class ISOFormatters: @unchecked Sendable {
    private let lock = NSLock()
    private let withFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private let plain = ISO8601DateFormatter()

    func string(from date: Date) -> String { lock.withLock { withFraction.string(from: date) } }
    func date(from string: String) -> Date? { lock.withLock { withFraction.date(from: string) ?? plain.date(from: string) } }
}
private let isoFormatters = ISOFormatters()

/// "2026-11-05T14:00:02.682Z", the way the Electron version wrote times.
public func isoString(_ date: Date) -> String { isoFormatters.string(from: date) }

/// Reads ISO 8601 times with or without fractional seconds.
public func parseISO(_ string: String?) -> Date? {
    guard let string, !string.isEmpty else { return nil }
    return isoFormatters.date(from: string)
}
