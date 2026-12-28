// A script or a Shortcut of yours, run when a meeting is saved (Settings › Storage › When a meeting
// is saved), for what Oatcake doesn't do itself: copying the meeting somewhere else, say, or sending
// it on. Oatcake itself still doesn't send a meeting anywhere; what it runs can, as its owner's
// choice, which is why there's no webhook (#177). Which meetings it runs for, and with what, is decided here; it's run
// through AfterSaveRunner, so the tests can stand in for the process.
//
// It runs once for each meeting saved while it's set, when the meeting is ready: as its summary and
// to-dos are first written after the save, so the files a script would want are all there, or
// straight after the save for a call saved with the transcript only, which gets no summary. (The app
// also waits for a call's kept audio to be written into the meeting.) As for to-dos going to
// Reminders, the meeting is noted as waiting when it's saved (WaitingMeetings). Once it's ready it's
// noted as that too, and it's crossed off as its run starts, so writing the summary again (Write
// summary on an emptied summary, Regenerate, a relaunch) never runs it twice, naming the voices later
// isn't a new save, and a meeting saved before it was set never runs it at all; and a run that a quit
// kept from starting still happens after the next launch.

import Foundation

/// How long a script or Shortcut gets before it's stopped: room for one that copies a long call's
/// audio or sends the meeting somewhere, while one that's stuck (a Shortcut waiting for an answer in
/// a dialog nobody sees, say) isn't left running for ever.
public let afterSaveTimeout: TimeInterval = 5 * 60

/// macOS's own command for running a Shortcut.
let shortcutsCommand = URL(fileURLWithPath: "/usr/bin/shortcuts")

/// The log starts afresh, as a run starts, once it's bigger than this: it's for seeing what the last
/// few runs did, not a history.
let afterSaveLogLimit = 1_000_000

/// What runs for a saved meeting, and what it's given.
public struct AfterSaveCommand: Equatable, Sendable {
    public var executable: URL
    public var arguments: [String]
    /// The meeting's folder: where it runs.
    public var directory: URL
    /// What it is, as said when it fails: "script export.sh", "Shortcut “Add to Notes”".
    public var name: String
    /// The meeting's title, for the same.
    public var meeting: String
}

/// How a script or Shortcut ended.
public enum AfterSaveExit: Equatable, Sendable {
    /// It exited with this status: 0 when it went well.
    case status(Int32)
    /// A signal stopped it: one of its own, or another program's.
    case signal(Int32)
    /// It was still going when its time was up, and was stopped.
    case timedOut
}

/// Runs a script or Shortcut: as a process of its own in the app (AfterSaveProcess); a stand-in in the tests.
public protocol AfterSaveRunner: Sendable {
    /// Runs `command` to its end, with what it prints added to the end of `log`, and stops it if it's
    /// still going after `timeout` seconds. Throws when it can't be started.
    func run(_ command: AfterSaveCommand, log: URL, timeout: TimeInterval) async throws -> AfterSaveExit
}

/// A meeting has just been saved from `recording`: with a script or Shortcut set, it runs once the
/// meeting is ready (afterSaveCommand). Saved with nothing set, nothing ever runs for it.
func expectAfterSave(recording: String, config: Config, file: URL = Paths.afterSave, now: Date = Date()) throws {
    guard config.runsAfterSave else { return }
    try changeWaiting(file, now: now) { $0.waiting[recording] = isoString(now) }
}

/// Why the script at `path` can't be run, or nil when it can: said under it in Settings, and when a
/// meeting it was to run for is ready. Looked at before it's started, because the error Process gives
/// for a file that isn't executable says the file doesn't exist.
public func scriptProblem(_ path: String) -> String? {
    var folder: ObjCBool = false
    guard FileManager.default.fileExists(atPath: path, isDirectory: &folder) else { return "It isn’t there any more." }
    if folder.boolValue { return "It’s a folder, not a script." }
    guard FileManager.default.isExecutableFile(atPath: path) else { return "It isn’t executable. In Terminal, chmod +x makes it so." }
    return nil
}

/// What's set to run now, given the meeting in `dir`; nil when nothing is.
private func commandSet(_ config: Config, dir: URL, title: String) -> AfterSaveCommand? {
    switch config.afterSave {
    case .script:
        // The meeting's folder is the script's one argument, and the folder it runs in: `$1`, or `cat summary.md`.
        guard let path = config.afterSaveScript, !path.isEmpty else { return nil }
        return AfterSaveCommand(executable: URL(fileURLWithPath: path), arguments: [dir.path], directory: dir,
                                name: "script \((path as NSString).lastPathComponent)", meeting: title)
    case .shortcut:
        guard let shortcut = config.afterSaveShortcut, !shortcut.trimmed.isEmpty else { return nil }
        return AfterSaveCommand(executable: shortcutsCommand, arguments: ["run", shortcut, "--input-path", dir.path], directory: dir,
                                name: "Shortcut “\(shortcut)”", meeting: title)
    case .off:
        return nil
    }
}

/**
 * The meeting at `rel` is ready: its summary and to-dos have just been written for the first time, or
 * it was saved with the transcript only. Or `part`, a part of it carried on, is: its section of the
 * summary has just been written, or it was saved with the transcript only. Those of its recordings
 * that are waiting are returned, for a run to be queued, and noted as ready, with where the meeting
 * is: they're crossed off when the run starts (afterSaveCommand), so one that a quit, crash or update
 * keeps from starting still runs after the next launch (afterSaveOwed). With nothing set to run now,
 * they're crossed off at once and none are returned: one turned off meanwhile doesn't run for it
 * once it's back on. Throws, saying so, when the record can't be read or written; nothing runs then.
 *
 * A summary of the whole meeting is of every part in it so far, so with no `part` each of them that's
 * waiting is ready, and it runs once for them all: but not the parts in `later`, whose own sections
 * are still to be written after it.
 */
public func afterSaveReady(meeting rel: String, part: String? = nil, later: Set<String> = [], config: Config,
                           file: URL = Paths.afterSave, now: Date = Date()) throws -> [String] {
    // Only meeting.json: the transcript needn't be read for this.
    guard let dir = try? resolveInside(config.meetingsRoot, rel),
          let meta = fileInside(config.meetingsRoot, dir, "meeting.json").flatMap({ tryJSON(MeetingMeta.self, $0) }),
          meta.recording != nil else { return [] }
    let command = commandSet(config, dir: dir, title: titleOfMeeting(rel, meta))
    let candidates = part.map { [$0] } ?? meta.recordings.filter { !later.contains($0) }
    do {
        return try changeWaiting(file, now: now) { record in
            let ready = candidates.filter { record.waiting[$0] != nil }
            guard command != nil else {
                for id in ready { record.waiting.removeValue(forKey: id) }
                return []
            }
            for id in ready { record.ready = (record.ready ?? [:]).merging([id: rel]) { _, new in new } }
            return ready
        }
    } catch {
        // Not run: without the record, nothing would keep it from running twice.
        guard let command else { return [] }
        throw OatcakeError("“\(command.meeting)” is saved, but your \(command.name) didn’t run: \(error.localizedDescription)")
    }
}

/**
 * The turn has come of a run queued for the meeting saved from `recordings` (afterSaveReady), last
 * seen at `rel`. The meeting is found where it is now, from its recordings, so one renamed or moved
 * while it waited still runs, and they're crossed off, so it never runs twice for them. Returns what's
 * set to run now, given the meeting's folder: set now rather than when it was saved, as it may have
 * been changed or turned off meanwhile. Nil when nothing is to run: nothing is set (they're crossed off
 * all the same), they've been crossed off already (another run took them), or the meeting can't be
 * found (deleted, in the Trash, or the Meetings folder isn't there), which leaves them owed, to run
 * after a later launch if it's back by then. Throws, saying so, when what's set can't be run; it isn't
 * tried again. Blocking: a meeting that has moved is looked for through the whole Meetings folder.
 */
public func afterSaveCommand(recordings: [String], near rel: String?, config: Config,
                             file: URL = Paths.afterSave, now: Date = Date()) throws -> AfterSaveCommand? {
    guard let first = recordings.first,
          let found = Recordings.meetingPath(of: first, near: rel, meetingsRoot: config.meetingsRoot),
          let dir = try? resolveInside(config.meetingsRoot, found),
          let meta = fileInside(config.meetingsRoot, dir, "meeting.json").flatMap({ tryJSON(MeetingMeta.self, $0) }) else { return nil }
    let command = commandSet(config, dir: dir, title: titleOfMeeting(found, meta))
    // Crossed off whatever's set now: one turned off meanwhile doesn't run for it once it's back on.
    let wasWaiting: Bool
    do {
        wasWaiting = try changeWaiting(file, now: now) { record in
            recordings.map { record.waiting.removeValue(forKey: $0) != nil }.contains(true)
        }
    } catch {
        // Not run: without the note crossed off, the next launch could run it again.
        guard let command else { return nil }
        throw OatcakeError("“\(command.meeting)” is saved, but your \(command.name) didn’t run: \(error.localizedDescription)")
    }
    guard wasWaiting, let command else { return nil }
    if config.afterSave == .script, let problem = scriptProblem(command.executable.path) {
        logFailure(.calls, "Running a script: it isn't there, or isn't one that can be run")
        throw OatcakeError("“\(command.meeting)” is saved, but your \(command.name) didn’t run. \(problem)")
    }
    return command
}

/**
 * At launch: the meetings that were ready and whose run never started (Oatcake quit, crashed or was
 * updated first), each where it is now, with the recordings it's owed for, oldest first. A meeting
 * owed for several (its first part and a part carried on, say) is listed once, so it runs once. One
 * that can't be found is left out, and stays owed. Blocking: it may look through the Meetings folder.
 */
public func afterSaveOwed(meetingsRoot: URL, file: URL = Paths.afterSave, now: Date = Date()) -> [(meeting: String, recordings: [String])] {
    guard let ready = try? changeWaiting(file, now: now, { record in record.ready?.filter { record.waiting[$0.key] != nil } ?? [:] }) else { return [] }
    var owed: [(meeting: String, recordings: [String])] = []
    for (id, rel) in ready.sorted(by: { $0.key < $1.key }) {
        guard let found = Recordings.meetingPath(of: id, near: rel, meetingsRoot: meetingsRoot) else { continue }
        if let i = owed.firstIndex(where: { $0.meeting == found }) { owed[i].recordings.append(id) } else { owed.append((found, [id])) }
    }
    return owed
}

/**
 * Runs what afterSaveCommand gave, through `runner`, with what it prints going into `log` between a
 * line saying what ran, when and for which meeting, and one saying how it ended. Returns what to say
 * when it couldn't be started or didn't end well: with its last line of output, and where the rest
 * is. Nil when it exited with 0. Whatever happens, the meeting is left as it is.
 */
public func runAfterSave(_ command: AfterSaveCommand, runner: AfterSaveRunner, log: URL = Paths.afterSaveLog,
                         timeout: TimeInterval = afterSaveTimeout) async -> String? {
    let failed = { (why: String) in "“\(command.meeting)” is saved, but your \(command.name) \(why)" }
    // Moved, renamed or deleted while it waited its turn: Process would say only that a file doesn't exist.
    guard FileManager.default.isDirectory(command.directory) else {
        return failed("didn’t run: the meeting was moved, renamed or deleted before its turn came.")
    }
    let shown = (log.path as NSString).abbreviatingWithTildeInPath
    let line = ([command.executable.path] + command.arguments).map { $0.contains(" ") ? "\"\($0)\"" : $0 }.joined(separator: " ")
    let started: UInt64
    do {
        started = try beginLog(log, "Running \(line) for “\(command.meeting)”")
    } catch {
        logFailure(.calls, "Writing the log of a script or Shortcut", error)
        return failed("didn’t run: its log couldn’t be written. \(error.localizedDescription)")
    }
    let exit: AfterSaveExit
    do {
        exit = try await runner.run(command, log: log, timeout: timeout)
    } catch {
        logFailure(.calls, "Starting a script or Shortcut", error)
        // A script without its #! line is one that can't be started, and Process's word for it is "Exec format error".
        let why = (error as NSError).domain == NSPOSIXErrorDomain && (error as NSError).code == Int(ENOEXEC)
            ? "Its first line has to say what runs it, such as #!/bin/zsh." : error.localizedDescription
        addToLog(log, "Couldn’t be started. \(why)")
        return failed("couldn’t be started. \(why)")
    }
    let printed = lastLine(log, from: started).map { ": " + $0.trimmingCharacters(in: CharacterSet(charactersIn: ". ")) } ?? ""
    switch exit {
    case .status(let status):
        addToLog(log, "Exited with status \(status).")
        if status != 0 { logFailure(.calls, "Running a script or Shortcut", exitStatus(status)) }
        return status == 0 ? nil : failed("stopped with status \(status)\(printed). What it printed is in \(shown).")
    case .signal(let signal):
        addToLog(log, "Stopped by signal \(signal).")
        logFailure(.calls, "Running a script or Shortcut", exitStatus(-signal))
        return failed("was stopped by signal \(signal)\(printed). What it printed is in \(shown).")
    case .timedOut:
        let minutes = Int((timeout / 60).rounded()), seconds = Int(timeout.rounded())
        let after = minutes >= 1 ? "\(minutes) minute\(minutes == 1 ? "" : "s")" : "\(seconds) second\(seconds == 1 ? "" : "s")"
        logFailure(.calls, "Running a script or Shortcut: it took too long and was stopped")
        addToLog(log, "Still going after \(after), so it was stopped.")
        return failed("was still going after \(after), so it was stopped. What it printed is in \(shown).")
    }
}

/// Starts a run's entry in the log with `line`, and returns where what the run prints will start.
/// Made for your user account alone, as what a script prints may be from the meeting, and started
/// afresh once it's grown past afterSaveLogLimit.
private func beginLog(_ log: URL, _ line: String) throws -> UInt64 {
    try FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
    let size = (try? FileManager.default.attributesOfItem(atPath: log.path))?[.size] as? Int
    if size.map({ $0 > afterSaveLogLimit }) ?? true { try writeAtomic(log, "", permissions: 0o600) }
    addToLog(log, line)
    return (try? FileManager.default.attributesOfItem(atPath: log.path))?[.size] as? UInt64 ?? 0
}

/// A line of Oatcake's own in the log, with the time, on a line of its own even when what the script
/// printed last had no newline. Not being able to write it changes nothing else.
private func addToLog(_ log: URL, _ line: String) {
    guard let handle = try? FileHandle(forUpdating: log) else { return }
    defer { try? handle.close() }
    guard let end = try? handle.seekToEnd() else { return }
    var newline = false
    if end > 0, (try? handle.seek(toOffset: end - 1)) != nil, let last = try? handle.read(upToCount: 1) { newline = last != Data("\n".utf8) }
    _ = try? handle.seekToEnd()
    try? handle.write(contentsOf: Data(((newline ? "\n" : "") + "[\(isoString(Date()))] \(line)\n").utf8))
}

/// The last line with something on it that this run printed (from `offset` on), cut short if it's
/// long. Only the end of what it printed is read: a script can print a great deal.
private func lastLine(_ log: URL, from offset: UInt64) -> String? {
    guard let handle = try? FileHandle(forReadingFrom: log) else { return nil }
    defer { try? handle.close() }
    guard let end = try? handle.seekToEnd(), (try? handle.seek(toOffset: max(offset, end > 4096 ? end - 4096 : 0))) != nil,
          let data = try? handle.readToEnd() else { return nil }
    guard let last = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).last(where: { !String($0).trimmed.isEmpty }) else { return nil }
    let text = String(last).trimmed
    return text.count > 200 ? String(text.prefix(200)) + "…" : text
}

/**
 * Runs a script or Shortcut as a process of its own, in the meeting's folder, with the environment
 * Oatcake's helpers get (ShellEnvironment): an app is given a short PATH by macOS, so a script names
 * other programs by their full path, or sets PATH itself. Nothing waits on a thread meanwhile: its
 * end is heard from the process's termination handler, and its time limit is kept on a queue of its own.
 */
public struct AfterSaveProcess: AfterSaveRunner {
    public init() {}

    public func run(_ command: AfterSaveCommand, log: URL, timeout: TimeInterval) async throws -> AfterSaveExit {
        // Straight into the log rather than through a pipe Oatcake reads: a script that leaves
        // something running in the background with its output open can't keep this waiting. Appended,
        // so what that something prints later can't write over the lines after it.
        let fd = open(log.path, O_WRONLY | O_APPEND | O_CLOEXEC)
        guard fd >= 0 else { throw OatcakeError("Its log couldn’t be opened: \(String(cString: strerror(errno)))") }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        let process = Process()
        process.executableURL = command.executable
        process.arguments = command.arguments
        process.currentDirectoryURL = command.directory
        process.environment = ShellEnvironment.childEnvironment()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        let timedOut = Locked(false)
        return try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { process in
                try? output.close()
                continuation.resume(returning: timedOut.value ? .timedOut
                    : process.terminationReason == .uncaughtSignal ? .signal(process.terminationStatus) : .status(process.terminationStatus))
            }
            do {
                try process.run()
            } catch {
                try? output.close()
                continuation.resume(throwing: error)
                return
            }
            DispatchQueue(label: "oatcake.after-save-time-limit").asyncAfter(deadline: .now() + timeout) {
                guard process.isRunning else { return }
                timedOut.value = true
                // With what it started, which would otherwise go on with Oatcake's permissions.
                stopWithWhatItStarted(process)
            }
        }
    }
}

/// The names of the Shortcuts on this Mac, as `shortcuts list` gives them, for Settings to choose
/// from; nil when they couldn't be listed. Waited for on a queue of its own: runCapturing holds the
/// thread it's called on, which mustn't be one of the threads Swift's tasks share.
public func shortcutNames() async -> [String]? {
    await withCheckedContinuation { continuation in
        DispatchQueue(label: "oatcake.shortcuts-list", qos: .userInitiated).async {
            continuation.resume(returning: (try? runCapturing(shortcutsCommand.path, ["list"], timeout: 30)).map(shortcutList))
        }
    }
}

/// `shortcuts list`'s output as names, one a line, each once, in the order the picker shows them.
func shortcutList(_ output: String) -> [String] {
    var seen = Set<String>()
    return output.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.trimmed.isEmpty && seen.insert($0).inserted }
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
}
