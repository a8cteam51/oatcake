import Foundation
@testable import OatcakeCore
import Testing

/// Stands in for the process: it keeps what it was asked to run, adds what it's told to print to the
/// log, and ends as it's told (or can't be started, with `failure`).
private final class FakeRunner: AfterSaveRunner, @unchecked Sendable {
    private let lock = NSLock()
    private var commands: [AfterSaveCommand] = []
    let printing: String
    let exit: AfterSaveExit
    let failure: Error?

    init(printing: String = "", exit: AfterSaveExit = .status(0), failure: Error? = nil) {
        self.printing = printing
        self.exit = exit
        self.failure = failure
    }

    var ran: [AfterSaveCommand] { lock.withLock { commands } }

    func run(_ command: AfterSaveCommand, log: URL, timeout: TimeInterval) async throws -> AfterSaveExit {
        lock.withLock { commands.append(command) }
        if let failure { throw failure }
        let handle = try FileHandle(forWritingTo: log)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(printing.utf8))
        return exit
    }
}

/// A Meetings folder with one meeting saved from a recording, a script to run in a folder of its own,
/// and the record of which meetings are waiting and the log, in a data folder of their own.
private struct SavedMeeting {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-after-save-\(UUID().uuidString)")
    var record: URL { tmp.appendingPathComponent("data/after-save.json") }
    var log: URL { tmp.appendingPathComponent("data/after-save.log") }
    var script: URL { tmp.appendingPathComponent("scripts/export.sh") }
    var config = Config.defaults()
    let meeting = "2026-12-01 1200 Weekly sync"
    let recording = "2026-12-01T12-00-00-000Z"
    var folder: URL { config.meetingsRoot.appendingPathComponent(meeting) }

    init(_ choice: AfterSave = .script, script body: String = "#!/bin/sh\nexit 0\n") throws {
        config.myName = "Jane Doe"
        config.outputDir = tmp.appendingPathComponent("Meetings").path
        config.afterSave = choice
        config.afterSaveScript = script.path
        config.afterSaveShortcut = "Add to Notes"
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try writeAtomic(folder.appendingPathComponent("meeting.json"),
                        #"{"title":"Weekly sync","startedAt":"2026-12-01T12:00:00.000Z","recording":"\#(recording)"}"#)
        try FileManager.default.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
        try writeAtomic(script, body, permissions: 0o755)
    }

    /// The meeting has just been saved, with the setting as `config` has it.
    func saved() throws { try expectAfterSave(recording: recording, config: config, file: record) }

    /// The meeting (or `part`) is ready (its summary written, or saved with the transcript only), and
    /// its turn comes straight away.
    func ready(part: String? = nil, later: Set<String> = [], config: Config? = nil) throws -> AfterSaveCommand? {
        let config = config ?? self.config
        let ready = try afterSaveReady(meeting: meeting, part: part, later: later, config: config, file: record)
        return try afterSaveCommand(recordings: ready, near: meeting, config: config, file: record)
    }

    func remove() { try? FileManager.default.removeItem(at: tmp) }
}

@Suite struct AfterSaveTests {
    /// A record of the meetings waiting that's there and can't be read is an error, not "none
    /// waiting": a meeting saved isn't noted in it, one that's ready says its script didn't run and
    /// why, and the file is left byte for byte as it was.
    @Test func aRecordThatCannotBeReadIsLeftAsItIs() throws {
        let library = try SavedMeeting()
        defer { library.remove() }
        try FileManager.default.createDirectory(at: library.record.deletingLastPathComponent(), withIntermediateDirectories: true)
        let damaged = #"{"waiting":{"2026-11-30T09-00-00-000Z":"#
        try damaged.write(to: library.record, atomically: true, encoding: .utf8)
        let why = "Oatcake couldn’t read after-save.json, in its data folder, so it has left it as it is. Fix the file, or move it out of that folder to start afresh."
        #expect(throws: OatcakeError(why)) { try library.saved() }
        #expect(throws: OatcakeError("“Weekly sync” is saved, but your script export.sh didn’t run: \(why)")) { try library.ready() }
        #expect(readText(library.record) == damaged)
    }

    /// The script is given the meeting's folder, as its one argument and the folder it runs in, the
    /// first time the meeting is ready, and only then: writing its summary again runs nothing.
    @Test func runsOnceWhenTheMeetingIsReady() throws {
        let library = try SavedMeeting()
        defer { library.remove() }
        try library.saved()
        let command = try #require(try library.ready())
        #expect(command.executable == library.script)
        #expect(command.arguments == [library.folder.path])
        #expect(command.directory.path == library.folder.path)
        #expect(command.name == "script export.sh" && command.meeting == "Weekly sync")
        #expect(try library.ready() == nil)
        // The record is the file, so a relaunch reads the same.
        #expect(tryJSON(WaitingMeetings.self, library.record)?.waiting.isEmpty == true)
    }

    /// A part carried on (Carry On Recording) runs it again, once, when the part is ready: its own
    /// section written, or saved with the transcript only. That doesn't touch the meeting's own turn,
    /// which may still be waiting for its summary. A summary of the whole meeting (it had none, or
    /// Write summary after one failed) is of the parts in it too, and runs it once for them all,
    /// except for parts whose own sections are still to be written after it.
    @Test func aPartCarriedOnRunsItAgain() throws {
        let library = try SavedMeeting()
        defer { library.remove() }
        let part = "2026-12-01T13-00-00-000Z"
        try writeAtomic(library.folder.appendingPathComponent("meeting.json"), #"""
            {"title":"Weekly sync","startedAt":"2026-12-01T12:00:00.000Z","recording":"\#(library.recording)",
             "carriedOn":[{"recording":"\#(part)","startedAt":"2026-12-01T13:00:00.000Z","at":1800}]}
            """#)
        func partSaved() throws { try expectAfterSave(recording: part, config: library.config, file: library.record) }
        func partReady() throws -> AfterSaveCommand? { try library.ready(part: part) }
        func waiting() -> [String] { tryJSON(WaitingMeetings.self, library.record)?.waiting.keys.sorted() ?? [] }

        // The meeting, then the part, each in its turn.
        try library.saved()
        #expect(try library.ready() != nil)
        try partSaved()
        #expect(try partReady()?.directory.path == library.folder.path)
        #expect(try partReady() == nil && library.ready() == nil)

        // The part saved with the transcript only while the meeting's summary is still to come: each runs.
        try library.saved()
        try partSaved()
        #expect(try partReady() != nil)
        #expect(waiting() == [library.recording])
        #expect(try library.ready() != nil)

        // One summary of the whole meeting, written for the part: once for both.
        try library.saved()
        try partSaved()
        #expect(try library.ready() != nil)
        #expect(try waiting().isEmpty && partReady() == nil)

        // With the part's own section still to come after it, the part waits for that.
        try library.saved()
        try partSaved()
        #expect(try library.ready(later: [part]) != nil)
        #expect(waiting() == [part])
        #expect(try partReady() != nil)
        #expect(waiting().isEmpty)
    }

    /// A run is crossed off as it starts, not as it's queued: one that Oatcake quit before starting
    /// is still owed at the next launch, and found there wherever its meeting has been renamed or
    /// moved to meanwhile. Once it has started, nothing runs it again.
    @Test func aRunThatNeverStartedRunsAfterTheNextLaunch() throws {
        let library = try SavedMeeting()
        defer { library.remove() }
        try library.saved()
        #expect(try afterSaveReady(meeting: library.meeting, config: library.config, file: library.record) == [library.recording])
        #expect(tryJSON(WaitingMeetings.self, library.record)?.ready == [library.recording: library.meeting])
        // Oatcake quits here, with the run queued. The meeting is renamed before it opens again.
        let renamed = "Team/2026-12-01 1200 Planning"
        try FileManager.default.createDirectory(at: library.config.meetingsRoot.appendingPathComponent("Team"), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: library.folder, to: library.config.meetingsRoot.appendingPathComponent(renamed))
        let owed = afterSaveOwed(meetingsRoot: library.config.meetingsRoot, file: library.record)
        #expect(owed.map(\.meeting) == [renamed] && owed.map(\.recordings) == [[library.recording]])
        // Its turn: the meeting where it is now, from the place it was last seen.
        let command = try #require(try afterSaveCommand(recordings: [library.recording], near: library.meeting, config: library.config, file: library.record))
        #expect(command.directory.path == library.config.meetingsRoot.appendingPathComponent(renamed).path && command.arguments == [command.directory.path])
        #expect(tryJSON(WaitingMeetings.self, library.record) == WaitingMeetings())
        #expect(afterSaveOwed(meetingsRoot: library.config.meetingsRoot, file: library.record).isEmpty)
        #expect(try afterSaveCommand(recordings: [library.recording], near: renamed, config: library.config, file: library.record) == nil)
    }

    /// A meeting owed for its first part and a part carried on runs once for both after a launch. One
    /// that has gone (deleted, or in the Trash) when its turn comes doesn't run, and stays owed, to run
    /// if it's back; one turned to Nothing before its turn is crossed off; one owed for 30 days is forgotten.
    @Test func whatsOwedRunsOnceAndOnlyForAMeetingThatsThere() throws {
        let library = try SavedMeeting()
        defer { library.remove() }
        let part = "2026-12-01T13-00-00-000Z"
        try writeAtomic(library.folder.appendingPathComponent("meeting.json"), #"""
            {"title":"Weekly sync","startedAt":"2026-12-01T12:00:00.000Z","recording":"\#(library.recording)",
             "carriedOn":[{"recording":"\#(part)","startedAt":"2026-12-01T13:00:00.000Z","at":1800}]}
            """#)
        try library.saved()
        try expectAfterSave(recording: part, config: library.config, file: library.record)
        #expect(try afterSaveReady(meeting: library.meeting, later: [part], config: library.config, file: library.record) == [library.recording])
        #expect(try afterSaveReady(meeting: library.meeting, part: part, config: library.config, file: library.record) == [part])
        let owed = afterSaveOwed(meetingsRoot: library.config.meetingsRoot, file: library.record)
        #expect(owed.count == 1 && owed.first?.meeting == library.meeting && owed.first?.recordings == [library.recording, part])

        // Gone when its turn comes: nothing runs, and it's still owed once the meeting is back.
        let away = library.tmp.appendingPathComponent("Trash/Weekly sync")
        try FileManager.default.createDirectory(at: away.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: library.folder, to: away)
        #expect(try afterSaveCommand(recordings: [library.recording, part], near: library.meeting, config: library.config, file: library.record) == nil)
        #expect(afterSaveOwed(meetingsRoot: library.config.meetingsRoot, file: library.record).isEmpty)
        try FileManager.default.moveItem(at: away, to: library.folder)
        #expect(afterSaveOwed(meetingsRoot: library.config.meetingsRoot, file: library.record).count == 1)

        // Once for both.
        #expect(try afterSaveCommand(recordings: [library.recording, part], near: library.meeting, config: library.config, file: library.record) != nil)
        #expect(try afterSaveCommand(recordings: [part], near: library.meeting, config: library.config, file: library.record) == nil)

        // Turned to Nothing before its turn: crossed off, and nothing runs once it's set again.
        try library.saved()
        #expect(try afterSaveReady(meeting: library.meeting, later: [part], config: library.config, file: library.record) == [library.recording])
        let off = with(library.config) { $0.afterSave = .off }
        #expect(try afterSaveCommand(recordings: [library.recording], near: library.meeting, config: off, file: library.record) == nil)
        #expect(try afterSaveCommand(recordings: [library.recording], near: library.meeting, config: library.config, file: library.record) == nil)

        // Nothing set when it's ready: crossed off then, and never queued.
        try library.saved()
        #expect(try afterSaveReady(meeting: library.meeting, config: off, file: library.record).isEmpty)
        #expect(tryJSON(WaitingMeetings.self, library.record) == WaitingMeetings())

        // Owed for 30 days, it's forgotten, waiting and ready alike.
        try library.saved()
        #expect(try afterSaveReady(meeting: library.meeting, later: [part], config: library.config, file: library.record) == [library.recording])
        #expect(afterSaveOwed(meetingsRoot: library.config.meetingsRoot, file: library.record, now: Date().addingTimeInterval(31 * 86_400)).isEmpty)
        #expect(tryJSON(WaitingMeetings.self, library.record) == WaitingMeetings())
    }

    /// A Shortcut is run with macOS's shortcuts command, by its name, with the meeting's folder as its input.
    @Test func aShortcutGetsTheMeetingsFolder() throws {
        let library = try SavedMeeting(.shortcut)
        defer { library.remove() }
        try library.saved()
        let command = try #require(try library.ready())
        #expect(command.executable.path == "/usr/bin/shortcuts")
        #expect(command.arguments == ["run", "Add to Notes", "--input-path", library.folder.path])
        #expect(command.name == "Shortcut “Add to Notes”")
    }

    /// Off, nothing runs: a meeting saved while it's off never runs anything, and one saved while it
    /// was on that's ready after it's turned off doesn't either, even once it's back on. A script or
    /// Shortcut picked with none chosen is off too. What's set when the meeting is ready is what runs.
    @Test func turningItOffStopsIt() throws {
        let off = try SavedMeeting(.off)
        defer { off.remove() }
        try off.saved()
        #expect(!FileManager.default.fileExists(atPath: off.record.path))
        #expect(try off.ready(config: with(off.config) { $0.afterSave = .script }) == nil)

        let library = try SavedMeeting()
        defer { library.remove() }
        try library.saved()
        #expect(try library.ready(config: with(library.config) { $0.afterSave = .off }) == nil)
        #expect(try library.ready() == nil)

        let changed = try SavedMeeting()
        defer { changed.remove() }
        try changed.saved()
        #expect(try changed.ready(config: with(changed.config) { $0.afterSave = .shortcut })?.name == "Shortcut “Add to Notes”")

        var config = Config.defaults()
        config.afterSave = .script
        #expect(!config.runsAfterSave)
        config.afterSaveScript = "/tmp/export.sh"
        #expect(config.runsAfterSave)
        config.afterSave = .shortcut
        config.afterSaveShortcut = "  "
        #expect(!config.runsAfterSave)
    }

    /// A script that isn't there, isn't executable or is a folder is said, rather than left to
    /// Process, which calls all three a file that doesn't exist. It isn't tried again.
    @Test func aScriptThatCantRunIsSaid() throws {
        let library = try SavedMeeting()
        defer { library.remove() }
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: library.script.path)
        #expect(scriptProblem(library.script.path) == "It isn’t executable. In Terminal, chmod +x makes it so.")
        try library.saved()
        #expect(throws: OatcakeError("“Weekly sync” is saved, but your script export.sh didn’t run. It isn’t executable. In Terminal, chmod +x makes it so.")) {
            try library.ready()
        }
        #expect(try library.ready() == nil)

        try FileManager.default.removeItem(at: library.script)
        #expect(scriptProblem(library.script.path) == "It isn’t there any more.")
        #expect(scriptProblem(library.tmp.path) == "It’s a folder, not a script.")
    }

    /// How it ended goes in the log, after what it printed and a line saying what ran. Exiting with 0 is
    /// said nowhere else; anything else is said with its last line of output, and where the rest is.
    @Test func howItEndedIsSaidAndLogged() async throws {
        let library = try SavedMeeting()
        defer { library.remove() }
        try library.saved()
        let command = try #require(try library.ready())
        let shown = (library.log.path as NSString).abbreviatingWithTildeInPath

        let fine = FakeRunner(printing: "Copied.\n")
        #expect(await runAfterSave(command, runner: fine, log: library.log) == nil)
        #expect(fine.ran == [command])
        var log = try String(contentsOf: library.log, encoding: .utf8)
        #expect(log.contains("] Running \(library.script.path) \"\(library.folder.path)\" for “Weekly sync”\nCopied.\n["))
        #expect(log.hasSuffix("] Exited with status 0.\n"))
        // Only your user account can read it: what a script prints may be from the meeting.
        #expect(try FileManager.default.attributesOfItem(atPath: library.log.path)[.posixPermissions] as? Int == 0o600)

        // Its last line, without a newline after it, still leaves Oatcake's own on a line of their own.
        let failing = FakeRunner(printing: "Working…\nCouldn’t reach the server.\n\n", exit: .status(2))
        #expect(await runAfterSave(command, runner: failing, log: library.log)
                == "“Weekly sync” is saved, but your script export.sh stopped with status 2: Couldn’t reach the server. What it printed is in \(shown).")
        let quiet = FakeRunner(printing: "no newline", exit: .signal(9))
        #expect(await runAfterSave(command, runner: quiet, log: library.log)
                == "“Weekly sync” is saved, but your script export.sh was stopped by signal 9: no newline. What it printed is in \(shown).")
        log = try String(contentsOf: library.log, encoding: .utf8)
        #expect(log.contains("no newline\n[") && log.hasSuffix("] Stopped by signal 9.\n"))
        // Only this run's output is quoted: the run before it said something.
        let slow = FakeRunner(exit: .timedOut)
        #expect(await runAfterSave(command, runner: slow, log: library.log)
                == "“Weekly sync” is saved, but your script export.sh was still going after 5 minutes, so it was stopped. What it printed is in \(shown).")
        let unstartable = FakeRunner(failure: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOEXEC)))
        #expect(await runAfterSave(command, runner: unstartable, log: library.log)
                == "“Weekly sync” is saved, but your script export.sh couldn’t be started. Its first line has to say what runs it, such as #!/bin/zsh.")

        // A meeting moved or deleted while it waited its turn isn't left to Process to say.
        let moved = with(command) { $0.directory = library.tmp.appendingPathComponent("Meetings/Elsewhere") }
        #expect(await runAfterSave(moved, runner: fine, log: library.log)
                == "“Weekly sync” is saved, but your script export.sh didn’t run: the meeting was moved, renamed or deleted before its turn came.")
        #expect(fine.ran.count == 1)

        // Grown past its limit, it starts afresh as a run starts.
        try writeAtomic(library.log, String(repeating: "x", count: afterSaveLogLimit + 1), permissions: 0o600)
        #expect(await runAfterSave(command, runner: fine, log: library.log) == nil)
        log = try String(contentsOf: library.log, encoding: .utf8)
        #expect(log.hasPrefix("[") && !log.contains("xxx"))
    }

    /// A real script, run as Oatcake runs it: in the meeting's folder, given its path, with what it
    /// prints (errors too) in the log.
    @Test func runsARealScript() async throws {
        let library = try SavedMeeting(script: "#!/bin/sh\necho \"in $(pwd)\"\necho \"given $1\"\necho 'went wrong' >&2\nexit 3\n")
        defer { library.remove() }
        try library.saved()
        let command = try #require(try library.ready())
        let said = await runAfterSave(command, runner: AfterSaveProcess(), log: library.log)
        #expect(said?.hasPrefix("“Weekly sync” is saved, but your script export.sh stopped with status 3: went wrong. ") == true)
        let log = try String(contentsOf: library.log, encoding: .utf8)
        // The temporary folder is reached through a link (/var is /private/var), which pwd follows.
        #expect(log.contains("in ") && log.contains(" 1200 Weekly sync\ngiven \(library.folder.path)\nwent wrong\n["))
        #expect(log.hasSuffix("] Exited with status 3.\n"))
    }

    /// One that's still going when its time is up is stopped, outright if it won't stop when asked;
    /// one without its #! line can't be started, and that's said.
    @Test func aRealScriptIsStoppedOrCantStart() async throws {
        let library = try SavedMeeting(script: "#!/bin/sh\nexec sleep 30\n")
        defer { library.remove() }
        try library.saved()
        let command = try #require(try library.ready())
        // Well short of the 30 seconds it would take, with room for a busy machine: this test can be
        // resumed only once other tests running beside it let go of the threads tasks share.
        var started = Date()
        #expect(try await AfterSaveProcess().run(command, log: library.log.creatingEmpty(), timeout: 0.3) == .timedOut)
        #expect(Date().timeIntervalSince(started) < 20)

        // This one would never end by itself.
        try writeAtomic(library.script, "#!/bin/sh\ntrap '' TERM\nwhile true; do sleep 0.1; done\n", permissions: 0o755)
        started = Date()
        #expect(try await AfterSaveProcess().run(command, log: library.log, timeout: 0.3) == .timedOut)
        #expect(Date().timeIntervalSince(started) < 25)

        try writeAtomic(library.script, "echo hello\n", permissions: 0o755)
        #expect(await runAfterSave(command, runner: AfterSaveProcess(), log: library.log, timeout: 1)
                == "“Weekly sync” is saved, but your script export.sh couldn’t be started. Its first line has to say what runs it, such as #!/bin/zsh.")
    }

    /// What a script started is stopped with it when its time is up: a `sleep` that goes when it's
    /// asked to, and one that won't (it ignores the request to stop), outright a few seconds later.
    /// What the test starts is stopped by its process ID whatever happens.
    @Test func whatAScriptStartedIsStoppedWithIt() async throws {
        let library = try SavedMeeting()
        let pids = library.tmp.appendingPathComponent("pids"), group = library.tmp.appendingPathComponent("group")
        defer {
            stopStarted(pids)
            library.remove()
        }
        try library.saved()
        let command = try #require(try library.ready())
        try writeAtomic(library.script, """
            #!/bin/sh
            echo $$ >> '\(pids.path)'
            ps -o pgid= -p $$ | tr -d ' ' > '\(group.path)'
            sleep 60 &
            echo $! >> '\(pids.path)'
            (trap '' TERM; exec sleep 60) &
            echo $! >> '\(pids.path)'
            wait
            """, permissions: 0o755)
        let started = Date()
        // Time enough for it to note what it started, even on a busy machine.
        #expect(try await AfterSaveProcess().run(command, log: library.log.creatingEmpty(), timeout: 2) == .timedOut)
        let noted = try String(contentsOf: pids, encoding: .utf8).split(whereSeparator: \.isNewline).compactMap { pid_t($0) }
        try #require(noted.count == 3)
        // It's the leader of a process group of its own, which is how what it started is reached.
        #expect(try String(contentsOf: group, encoding: .utf8).trimmed == String(noted[0]))
        let gone = [await hasGone(noted[0]), await hasGone(noted[1]), await hasGone(noted[2], within: 15)]
        #expect(gone == [true, true, true])
        #expect(Date().timeIntervalSince(started) < 25)
    }

    /// A call saved with it set is noted when it's saved, by its recording; naming its voices later
    /// isn't a new meeting.
    @Test func savingNotesTheMeeting() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-after-save-save-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let record = tmp.appendingPathComponent("data/after-save.json")
        let id = "2026-12-01T12-00-00-000Z"
        let dir = tmp.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let analysis = Analysis(title: "Weekly sync", startedAt: "2026-12-01T12:00:00.000Z", endedAt: "2026-12-01T12:30:00.000Z",
                                lines: [Line(speaker: me, start: 1, end: 3, text: "I’ll send the deck.")],
                                speakers: [], echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: voiceprintModel)
        try encodeJSON(analysis).write(to: dir.appendingPathComponent("analysis.json"), atomically: true, encoding: .utf8)
        let rec = Recording(id: id, dir: dir, title: "Weekly sync", folder: "", startedAt: Date(), state: .processed)
        var config = Config.defaults()
        config.myName = "Jane Doe"
        config.outputDir = tmp.appendingPathComponent("Meetings").path
        try FileManager.default.createDirectory(at: config.meetingsRoot, withIntermediateDirectories: true)
        config.keepAudio = true
        config.afterSave = .shortcut
        config.afterSaveShortcut = "Add to Notes"

        let path = try saveMeeting(config, rec, decisions: [:], folder: "", voiceprints: tmp.appendingPathComponent("voiceprints.json"),
                                   todoReminders: tmp.appendingPathComponent("data/todo-reminders.json"), afterSave: record)
        #expect(tryJSON(WaitingMeetings.self, record)?.waiting.keys.sorted() == [id])
        let ready = try afterSaveReady(meeting: path, config: config, file: record)
        #expect(try afterSaveCommand(recordings: ready, near: path, config: config, file: record)?.directory.lastPathComponent == (path as NSString).lastPathComponent)

        // Saved again into the same meeting (its voices named later): not noted again.
        try saveMeeting(config, rec, decisions: [:], folder: "", into: path, voiceprints: tmp.appendingPathComponent("voiceprints.json"),
                        todoReminders: tmp.appendingPathComponent("data/todo-reminders.json"), afterSave: record)
        #expect(tryJSON(WaitingMeetings.self, record)?.waiting.isEmpty == true)
    }

    /// Settings' list of Shortcuts: one a line, each once, in order whatever their capitals.
    @Test func shortcutsAreListedByName() {
        #expect(shortcutList("Turn Off The Fan\nAdd to Notes\n\nadd to notes 2\nAdd to Notes\n") == ["Add to Notes", "add to notes 2", "Turn Off The Fan"])
        #expect(shortcutList("").isEmpty)
    }

    /// Off to start with, and off for settings saved before there was a choice. (Kept as set:
    /// ConfigTests.everySettingIsSavedAndReadBack.)
    @Test func offToStartWith() throws {
        #expect(Config.defaults().afterSave == .off && Config.defaults().afterSaveScript == nil && Config.defaults().afterSaveShortcut == nil)
        let older = try JSONDecoder().decode(Config.self, from: Data(#"{"myName":"Jane Doe"}"#.utf8))
        #expect(older.afterSave == .off && !older.runsAfterSave)
    }
}

private extension URL {
    /// The file, made empty (for a log that a run's first line hasn't started).
    func creatingEmpty() throws -> URL {
        try FileManager.default.createDirectory(at: deletingLastPathComponent(), withIntermediateDirectories: true)
        try writeAtomic(self, "", permissions: 0o600)
        return self
    }
}
