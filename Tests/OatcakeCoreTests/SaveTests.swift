import AVFoundation
import Foundation
@testable import OatcakeCore
import Testing

@Suite struct SaveTests {
    /// Saving involves no model: the meeting is written, and its summary is a separate step that can fail and be tried again.
    @Test func savesWithoutTheModel() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-save-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let id = "2026-11-10T14-00-00-000Z"
        let recDir = tmp.appendingPathComponent(id), root = tmp.appendingPathComponent("Meetings")
        try FileManager.default.createDirectory(at: recDir, withIntermediateDirectories: true)
        let sourceIDs = [UUID(), UUID()]
        let call = CallInfo(title: "Weekly sync", folder: "", startedAt: "2026-11-10T14:00:00Z",
                            eventId: "sample-event", series: "sample-series", calendarIDs: sourceIDs)
        try writeAtomic(recDir.appendingPathComponent("call.json"), try encodeJSON(call))
        let analysis = Analysis(title: "Weekly sync", startedAt: "2026-11-10T14:00:00.000Z", endedAt: "2026-11-10T14:25:00.000Z",
                                lines: [Line(speaker: me, start: 1, end: 3, text: "Morning all."), Line(speaker: "A", start: 4, end: 6, text: "Hi John.")],
                                speakers: [SpeakerInfo(id: "A", seconds: 40, embedding: nil, suggestion: nil, quotes: [])],
                                echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: voiceprintModel)
        try encodeJSON(analysis).write(to: recDir.appendingPathComponent("analysis.json"), atomically: true, encoding: .utf8)
        var config = Config.defaults()
        config.myName = "John Doe"
        config.outputDir = root.path
        try FileManager.default.createDirectory(at: config.meetingsRoot, withIntermediateDirectories: true)
        config.keepAudio = true
        config.llm = LlmConfig(model: LlmConfig.ownServer) // no endpoint: the model can't be reached
        let rec = try #require(Recordings.get(id, recordings: tmp))
        #expect(rec.calendarIDs == sourceIDs && rec.series == "sample-series")

        let saved = try saveMeeting(config, rec, decisions: ["A": .name("Jane Doe")], folder: "", data: tmp)
        let out = root.appendingPathComponent(saved)
        #expect(FileManager.default.fileExists(atPath: out.appendingPathComponent("transcript.md").path))
        #expect(FileManager.default.fileExists(atPath: out.appendingPathComponent("meeting.json").path))
        #expect(!FileManager.default.fileExists(atPath: out.appendingPathComponent("summary.md").path))
        #expect(readText(out.appendingPathComponent("transcript.md")).contains("**[00:04] Jane Doe:** Hi John."))
        #expect(FileManager.default.fileExists(atPath: recDir.appendingPathComponent("saved.json").path))
        // Writing the summary fails while no model is set up, and leaves the meeting alone.
        await #expect(throws: OatcakeError("Set the endpoint and model in Settings first.")) { try await writeSummary(config, meeting: saved) }
        #expect(!FileManager.default.fileExists(atPath: out.appendingPathComponent("summary.md").path))

        // When the model has answered, its summary goes where the meeting is by then (it was renamed
        // meanwhile), and a to-do added in the meantime is kept above the model's.
        let meetings = Meetings(root: root)
        #expect(try meetings.read(saved).meta.series == "sample-series")
        let renamed = try meetings.retitle(saved, to: "Weekly sync with Jane")
        // The calendar's identifiers and the event's series stay with the meeting through a new title.
        #expect(try meetings.read(renamed).meta.calendarIDs == sourceIDs && meetings.read(renamed).meta.series == "sample-series")
        #expect(meetings.tree().find(renamed)?.calendarIDs == sourceIDs && meetings.tree().find(renamed)?.series == "sample-series")
        let metadata = readText(root.appendingPathComponent(renamed).appendingPathComponent("meeting.json"))
        #expect(!metadata.contains("sample-event"))
        try meetings.write(renamed, .todo, "- [ ] Added while the model was writing\n")
        try writeSummary(SummaryDraft(summary: "## Topic\nDone.\n", todo: "- [ ] From the model — Jane Doe\n"), config: config, meeting: renamed)
        let files = try meetings.read(renamed)
        #expect(files.summary == "## Topic\nDone.\n")
        #expect(files.todo == "- [ ] Added while the model was writing\n- [ ] From the model — Jane Doe\n")

        // Text typed into the summary while the model was writing is kept, with the model's below it.
        try meetings.write(renamed, .summary, "My own line.\n")
        try writeSummary(SummaryDraft(summary: "## Topic\nDone.\n", todo: ""), config: config, meeting: renamed)
        #expect(try meetings.read(renamed).summary == "My own line.\n\n## Topic\nDone.\n")
    }

    /// Regenerate puts the new part in place of the old and leaves the rest of the meeting alone. It
    /// writes nothing when that part was changed meanwhile, or the model's answer is empty or unreadable.
    @Test func regenerateReplacesOnePart() throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "Team/2026-11-09 1000 Weekly sync"
        let old = "## Old summary\nMy edits.\n"
        try meetings.write(rel, .summary, old)
        try meetings.write(rel, .transcript, "**[00:00] John:** A decision.\n")
        try meetings.write(rel, .notes, "- My notes\n")
        try meetings.write(rel, .todo, "- [x] Done\n- [ ] My own task\n")
        var config = Config.defaults()
        config.outputDir = meetings.root.path
        let before = try Meetings(root: meetings.root).read(rel)
        let draft = SummaryDraft(summary: "## New summary\nA decision.\n", todo: "- [ ] Generated task\n")
        try writeRegenerated(.summary, draft, config: config, meeting: rel, previous: old)
        var after = try Meetings(root: meetings.root).read(rel)
        // The new summary, with your notes as they are under their own heading at its end.
        let written = "## New summary\nA decision.\n\n## Your notes\n\n- My notes\n"
        #expect(after.summary == written)
        #expect(after.transcript == before.transcript && after.notes == before.notes && after.todo == before.todo && after.meta == before.meta)
        try writeRegenerated(.todos, draft, config: config, meeting: rel, previous: before.todo)
        after = try Meetings(root: meetings.root).read(rel)
        #expect(after.todo == draft.todo && after.summary == written && after.notes == before.notes)
        // Changed in another editor while the model was writing: what's there now stays.
        #expect(throws: (any Error).self) { try writeRegenerated(.summary, draft, config: config, meeting: rel, previous: old) }
        #expect(throws: (any Error).self) { try writeRegenerated(.todos, draft, config: config, meeting: rel, previous: before.todo) }
        // An empty summary, or to-dos that couldn't be read from the model's reply: the old ones stay.
        #expect(throws: (any Error).self) {
            try writeRegenerated(.summary, SummaryDraft(summary: " \n", todo: ""), config: config, meeting: rel, previous: written)
        }
        #expect(throws: (any Error).self) {
            try writeRegenerated(.todos, SummaryDraft(summary: "", todo: "", todoProblem: todosUnreadMessage), config: config, meeting: rel, previous: draft.todo)
        }
        after = try Meetings(root: meetings.root).read(rel)
        #expect(after.summary == written && after.todo == draft.todo)
        // A call the model now finds no to-dos in: the list is emptied.
        try writeRegenerated(.todos, SummaryDraft(summary: "", todo: ""), config: config, meeting: rel, previous: draft.todo)
        #expect(try Meetings(root: meetings.root).read(rel).todo == "")
    }

    /// Regenerate looks at the part as it is and writes the new one in a single step, under the lock
    /// every change to a meeting's files takes: a to-do added just before it writes (over MCP, here
    /// by another process), or an edit to the summary, stays, and the new part isn't written.
    @Test func regenerateDoesntWriteOverAChangeMadeAsItWrites() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "Team/2026-11-09 1000 Weekly sync"
        try meetings.write(rel, .todo, "- [ ] Send the deck — Jane Doe\n")
        try meetings.write(rel, .summary, "## Launch\n- March.\n")
        let config = with(Config.defaults()) { $0.outputDir = meetings.root.path }
        let dir = meetings.root.appendingPathComponent(rel)
        let draft = SummaryDraft(summary: "## New summary\n", todo: "- [ ] Regenerated\n")

        await #expect(throws: OatcakeError("The to-dos were changed while they were being regenerated.")) {
            try await whileAnotherProcessChanges(dir.appendingPathComponent("todo.md"), in: meetings.root, { addTodo($0, "Book the room — John Doe") }) {
                try writeRegenerated(.todos, draft, config: config, meeting: rel, previous: "- [ ] Send the deck — Jane Doe\n")
            }
        }
        #expect(readText(dir.appendingPathComponent("todo.md")) == "- [ ] Send the deck — Jane Doe\n- [ ] Book the room — John Doe\n")

        await #expect(throws: OatcakeError("The summary was changed while a new one was being written.")) {
            try await whileAnotherProcessChanges(dir.appendingPathComponent("summary.md"), in: meetings.root, { $0 + "- Edited elsewhere.\n" }) {
                try writeRegenerated(.summary, draft, config: config, meeting: rel, previous: "## Launch\n- March.\n")
            }
        }
        #expect(readText(dir.appendingPathComponent("summary.md")) == "## Launch\n- March.\n- Edited elsewhere.\n")
    }

    /// Naming a meeting's voices later puts the new names into its summary and to-dos as they are at
    /// that moment, read and written back under the lock every change to a meeting's files takes: a
    /// to-do added meanwhile (over MCP, here by another process, once the save has written
    /// meeting.json) stays, and so does one ticked.
    @Test func namingVoicesLaterKeepsAToDoAddedAsItSaves() async throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("oatcake-save-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        let recordings = tmp.appendingPathComponent("recordings"), root = tmp.appendingPathComponent("Meetings")
        let id = "2026-11-10T14-00-00-000Z"
        let recDir = recordings.appendingPathComponent(id)
        try fm.createDirectory(at: recDir, withIntermediateDirectories: true)
        try #"{"title":"Planning","folder":"","startedAt":"2026-11-10T14:00:00.000Z"}"#.write(to: recDir.appendingPathComponent("call.json"), atomically: true, encoding: .utf8)
        let analysis = Analysis(title: "Planning", startedAt: "2026-11-10T14:00:00.000Z", endedAt: "2026-11-10T14:25:00.000Z",
                                lines: [Line(speaker: me, start: 1, end: 2, text: "Shall we start?"), Line(speaker: "A", start: 10, end: 12, text: "Yes.")],
                                speakers: [SpeakerInfo(id: "A", seconds: 60, embedding: nil, suggestion: nil, quotes: [])],
                                echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: voiceprintModel)
        try encodeJSON(analysis).write(to: recDir.appendingPathComponent("analysis.json"), atomically: true, encoding: .utf8)
        var config = Config.defaults()
        config.myName = "John Doe"
        config.outputDir = root.path
        try fm.createDirectory(at: config.meetingsRoot, withIntermediateDirectories: true)
        let saved = try saveMeeting(config, try #require(Recordings.get(id, recordings: recordings)), decisions: ["A": .name("")],
                                    folder: "", title: "Planning", unchecked: true, data: tmp)
        #expect(Recordings.savedInfo(recDir)?.names == ["A": "Voice 1"])
        let dir = root.appendingPathComponent(saved)
        try writeAtomic(dir.appendingPathComponent("summary.md"), "## Budget\n- Voice 1 agreed it.\n")
        try writeAtomic(dir.appendingPathComponent("todo.md"), "- [ ] Send the figures — Voice 1\n- [ ] Call the printer — John Doe\n")

        let rec = try #require(Recordings.get(id, recordings: recordings))
        try await afterItsFirstChange(dir.appendingPathComponent("meeting.json"), anotherProcessChanges: dir.appendingPathComponent("todo.md"), in: root,
                                      { addTodo(toggleTodo($0, line: 1), "Book the room — John Doe") }) { [config] in
            try saveMeeting(config, rec, decisions: ["A": .name("Jane Smith")], folder: "", into: saved, data: tmp)
        }
        #expect(readText(dir.appendingPathComponent("todo.md")) == "- [ ] Send the figures — Jane Smith\n- [x] Call the printer — John Doe\n- [ ] Book the room — John Doe\n")
        #expect(readText(dir.appendingPathComponent("summary.md")) == "## Budget\n- Jane Smith agreed it.\n")
    }

    /**
     * Runs `body`, and as soon as `first` (a file `body` writes under the locks every change to a
     * meeting's files takes) has changed, changes `file` as another process would, as
     * whileAnotherProcessChanges does: it takes the lock on the Meetings folder `root` through its own
     * handle, reads `file`, and writes back what `change` makes of it once `body` is seen waiting for
     * the lock, or is over, or has had a second. So it lands after `body`'s first change and before
     * any it makes later under the locks: a later one that read `file` before it and writes it back
     * loses it. The lock is waited on, not polled for as holdingFolderLock does, so it's had the moment
     * `body`'s first change lets go of it.
     * On GCD's threads: the writers block, and Swift's own threads mustn't.
     */
    private func afterItsFirstChange(_ first: URL, anotherProcessChanges file: URL, in root: URL, _ change: @escaping @Sendable (String) -> String,
                                     _ body: @escaping @Sendable () throws -> Void) async throws {
        let before = readText(first)
        let result = await withCheckedContinuation { (done: CheckedContinuation<Result<Void, any Error>, Never>) in
            DispatchQueue.global().async {
                let finished = Locked(false)
                let other = DispatchGroup()
                DispatchQueue.global().async(group: other) {
                    let giveUp = DispatchTime.now() + 5
                    while readText(first) == before, !finished.value, DispatchTime.now() < giveUp { usleep(50) }
                    let fd = open(root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
                    defer { close(fd) }
                    flock(fd, LOCK_EX)
                    let read = readText(file)
                    let wait = DispatchTime.now() + 1
                    var seenWaiting = 0
                    while !finished.value, seenWaiting < 10, DispatchTime.now() < wait {
                        usleep(2_000)
                        // Its own handle on the folder, and one more while a change waits for the lock.
                        seenWaiting = openHandles(on: root) > 1 ? seenWaiting + 1 : 0
                    }
                    try? writeAtomic(file, change(read))
                }
                let result = Result { try body() }
                finished.value = true
                other.wait()
                done.resume(returning: result)
            }
        }
        try result.get()
    }

    /// A call isn't saved into a Meetings folder that isn't there: that would make it again, empty,
    /// where the meetings were. It isn't saved at all, and its recording waits as it was.
    @Test func notSavedWhileTheMeetingsFolderIsMissing() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-save-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let dir = tmp.appendingPathComponent("rec")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var config = Config.defaults()
        config.myName = "John Doe"
        config.outputDir = tmp.appendingPathComponent("Unplugged/Meetings").path
        let analysis = Analysis(title: "Call", startedAt: "2026-11-10T14:00:00.000Z", endedAt: "2026-11-10T14:30:00.000Z",
                                lines: [Line(speaker: me, start: 1, end: 3, text: "Morning."), Line(speaker: "A", start: 4, end: 6, text: "Hi.")],
                                speakers: [SpeakerInfo(id: "A", seconds: 1200, embedding: nil, suggestion: nil, quotes: [])],
                                echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: voiceprintModel)
        try encodeJSON(analysis).write(to: dir.appendingPathComponent("analysis.json"), atomically: true, encoding: .utf8)
        let rec = Recording(id: "2026-11-10T14-00-00-000Z", dir: dir, title: "Call", folder: "Team", startedAt: Date(), state: .processed)
        let before = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()

        let error = #expect(throws: OatcakeError.self) {
            try saveMeeting(config, rec, decisions: ["A": .name("Jane Doe")], folder: "Team", unchecked: true, data: tmp)
        }
        #expect(error?.message.hasPrefix("Your Meetings folder isn’t there") == true)
        #expect(!FileManager.default.fileExists(atPath: tmp.appendingPathComponent("Unplugged").path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted() == before)
    }

    /// Two voices merged into one person in review give one fingerprint for the call, from the one
    /// that spoke most. With no name set in Settings, your own lines are saved as "Me".
    @Test func mergedVoicesAndNoNameOfYourOwn() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-save-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let dir = tmp.appendingPathComponent("rec"), prints = tmp.appendingPathComponent("voiceprints.json")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var config = Config.defaults()
        config.myName = " "
        config.outputDir = tmp.appendingPathComponent("Meetings").path
        try FileManager.default.createDirectory(at: config.meetingsRoot, withIntermediateDirectories: true)
        config.keepAudio = true
        // B is a stray forty seconds of A; it's listed first here so that the order they come in isn't what decides.
        let analysis = Analysis(title: "Call", startedAt: "2026-11-10T14:00:00.000Z", endedAt: "2026-11-10T14:30:00.000Z",
                                lines: [Line(speaker: me, start: 1, end: 3, text: "Morning."), Line(speaker: "A", start: 4, end: 6, text: "Hi."), Line(speaker: "B", start: 20, end: 22, text: "Yes.")],
                                speakers: [SpeakerInfo(id: "B", seconds: 40, embedding: [0, 1], suggestion: nil, quotes: []),
                                           SpeakerInfo(id: "A", seconds: 1200, embedding: [1, 0], suggestion: nil, quotes: [])],
                                echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: voiceprintModel)
        try encodeJSON(analysis).write(to: dir.appendingPathComponent("analysis.json"), atomically: true, encoding: .utf8)
        let rec = Recording(id: "2026-11-10T14-00-00-000Z", dir: dir, title: "Call", folder: "", startedAt: Date(), state: .processed)

        let path = try saveMeeting(config, rec, decisions: ["A": .name("Jane Doe"), "B": .merge(into: "A")], folder: "", data: tmp)
        #expect(Voiceprints.load(prints).people["Jane Doe"]?.samples.map(\.embedding) == [[1, 0]])
        let files = try Meetings(root: config.meetingsRoot).read(path)
        #expect(files.transcript.hasPrefix("**[00:01] Me:** Morning.") && files.meta.participants == ["Me", "Jane Doe"])
    }

    /// A call whose audio wasn't told apart into voices (the voice model heard no speech in it) has
    /// its lines saved under "Call audio": a label, not someone who was there, so it isn't among the
    /// meeting's people. A voice nobody named is, as "Voice 1", until it's named.
    @Test func callAudioIsntSomeoneWhoWasThere() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-save-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        var config = Config.defaults()
        config.myName = "Jane Doe"
        config.outputDir = tmp.appendingPathComponent("Meetings").path
        try FileManager.default.createDirectory(at: config.meetingsRoot, withIntermediateDirectories: true)
        config.keepAudio = true
        func recording(_ id: String, _ speakers: [SpeakerInfo]) throws -> Recording {
            let dir = tmp.appendingPathComponent(id)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let analysis = Analysis(title: "Planning", startedAt: "2026-11-10T14:00:00.000Z", endedAt: "2026-11-10T14:30:00.000Z",
                                    lines: [Line(speaker: me, start: 1, end: 3, text: "Morning."), Line(speaker: "A", start: 4, end: 6, text: "Hello.")],
                                    speakers: speakers, echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: voiceprintModel)
            try encodeJSON(analysis).write(to: dir.appendingPathComponent("analysis.json"), atomically: true, encoding: .utf8)
            return Recording(id: id, dir: dir, title: "Planning", folder: "", startedAt: Date(), state: .processed)
        }
        let meetings = Meetings(root: config.meetingsRoot)
        let unsplit = try saveMeeting(config, try recording("2026-11-10T14-00-00-000Z", []), decisions: [:], folder: "", voiceprints: tmp.appendingPathComponent("v.json"))
        let files = try meetings.read(unsplit)
        #expect(files.transcript.contains("**[00:04] Call audio:** Hello."))
        #expect(files.meta.participants == ["Jane Doe"])
        let unnamed = try saveMeeting(config, try recording("2026-11-11T14-00-00-000Z", [SpeakerInfo(id: "A", seconds: 2, embedding: nil, suggestion: nil, quotes: [])]),
                                      decisions: ["A": .name("")], folder: "", voiceprints: tmp.appendingPathComponent("v.json"))
        #expect(try meetings.read(unnamed).meta.participants == ["Jane Doe", "Voice 1"])
    }

    /// Your own voice merged into you from a microphone several people were on, or from a file, is
    /// kept under your name, so Oatcake knows you next time; one merged into you from a call's audio
    /// isn't, and with no name in Settings there's nothing to keep it by. Fingerprints are made up.
    @Test func yourVoiceIsKeptFromATrackYouShare() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-save-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let prints = tmp.appendingPathComponent("voiceprints.json")
        var config = Config.defaults()
        config.myName = "Jane Doe"
        config.outputDir = tmp.appendingPathComponent("Meetings").path
        try FileManager.default.createDirectory(at: config.meetingsRoot, withIntermediateDirectories: true)
        config.keepAudio = true
        func recording(_ id: String, _ speakers: [SpeakerInfo], imported: Bool? = nil) throws -> Recording {
            let dir = tmp.appendingPathComponent(id)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let lines = speakers.enumerated().map { Line(speaker: $1.id, start: Double($0 * 10), end: Double($0 * 10 + 5), text: "Line \($0 + 1).") }
            let analysis = Analysis(title: "Room", startedAt: "2026-11-10T14:00:00.000Z", endedAt: "2026-11-10T14:30:00.000Z", lines: lines,
                                    speakers: speakers, echoLinesRemoved: 0, me: Analysis.Me(seconds: 0, quotes: []), warnings: [], embeddingModel: voiceprintModel)
            try encodeJSON(analysis).write(to: dir.appendingPathComponent("analysis.json"), atomically: true, encoding: .utf8)
            return Recording(id: id, dir: dir, title: "Room", folder: "", startedAt: Date(), state: .processed, imported: imported)
        }
        func voice(_ id: String, _ seconds: Double, _ embedding: [Float], microphone: Bool? = nil) -> SpeakerInfo {
            SpeakerInfo(id: id, seconds: seconds, embedding: embedding, suggestion: nil, quotes: [], microphone: microphone)
        }
        func yours() -> [[Float]] { Voiceprints.load(prints).people["Jane Doe"]?.samples.map(\.embedding) ?? [] }

        // A meeting in a room with a call: A on the call, C and D on the microphone, C being you.
        let room = try recording("2026-11-10T14-00-00-000Z", [voice("A", 600, [1, 0, 0]), voice("C", 300, [0, 1, 0], microphone: true),
                                                             voice("D", 200, [0, 0, 1], microphone: true)])
        let path = try saveMeeting(config, room, decisions: ["A": .name("John Smith"), "C": .merge(into: me), "D": .name("Joe Bloggs")], folder: "", data: tmp)
        #expect(yours() == [[0, 1, 0]] && Set(Voiceprints.load(prints).people.keys) == ["Jane Doe", "John Smith", "Joe Bloggs"])
        let files = try Meetings(root: config.meetingsRoot).read(path)
        #expect(files.transcript.contains("**[00:10] Jane Doe:** Line 2.") && files.meta.participants == ["Jane Doe", "John Smith", "Joe Bloggs"])

        // A voice from the call's audio merged into you is left alone.
        let call = try recording("2026-11-11T14-00-00-000Z", [voice("A", 600, [0.6, 0.8, 0]), voice("B", 300, [1, 0, 0])])
        try saveMeeting(config, call, decisions: ["A": .merge(into: me), "B": .name("John Smith")], folder: "", data: tmp)
        #expect(yours() == [[0, 1, 0]])

        // A file's voice merged into you is yours, and so is one merged into a voice that was.
        let file = try recording("2026-11-12T14-00-00-000Z", [voice("A", 100, [0, 0.8, 0.6]), voice("B", 40, [0, 0.6, 0.8])], imported: true)
        try saveMeeting(config, file, decisions: ["A": .merge(into: "B"), "B": .merge(into: me)], folder: "", data: tmp)
        #expect(yours() == [[0, 1, 0], [0, 0.8, 0.6]])

        // With no name of your own there's nothing to keep it under.
        config.myName = " "
        let nameless = try recording("2026-11-13T14-00-00-000Z", [voice("C", 300, [0, 1, 0], microphone: true)])
        try saveMeeting(config, nameless, decisions: ["C": .merge(into: me)], folder: "", data: tmp)
        #expect(yours().count == 2 && Voiceprints.load(prints).people["Me"] == nil)
    }

    /// Next time, a voice that matches the fingerprint kept of you is you: Who's who starts with it
    /// merged into you. Only a voice match, under your name as Settings has it.
    @Test func recognisedAsYouByVoiceOnly() {
        func voice(_ name: String, _ how: Suggestion.How) -> SpeakerInfo {
            SpeakerInfo(id: "C", seconds: 60, embedding: nil, suggestion: Suggestion(name: name, how: how, detail: "", score: 0.9), quotes: [], microphone: true)
        }
        #expect(recognisedAsYou(voice("Jane Doe", .voice), myName: " jane doe "))
        #expect(!recognisedAsYou(voice("Jane Doe", .transcript), myName: "Jane Doe") && !recognisedAsYou(voice("Jane Doe", .live), myName: "Jane Doe"))
        #expect(!recognisedAsYou(voice("Jane Smith", .voice), myName: "Jane Doe") && !recognisedAsYou(voice("", .voice), myName: " "))
        #expect(!recognisedAsYou(SpeakerInfo(id: "C", seconds: 60, embedding: nil, suggestion: nil, quotes: []), myName: "Jane Doe"))
    }

    /// Left to wait for Who's who (After a call), a call doesn't stop there when every voice in it is
    /// accounted for: named during the call, recognised by a match sure enough to name it with nobody
    /// checking, or recognised as you. What it's saved with is what Who's who would save, opened and
    /// saved as it is; a voice that would be "Voice N" there keeps it waiting.
    @Test func everyoneAccountedForIsWhatWhosWhoWouldSave() {
        func voice(_ id: String, _ name: String?, _ how: Suggestion.How = .voice, score: Double = 0.9, microphone: Bool? = nil) -> SpeakerInfo {
            SpeakerInfo(id: id, seconds: 60, embedding: nil, suggestion: name.map { Suggestion(name: $0, how: how, detail: "", score: how == .voice ? score : nil) },
                        quotes: [], microphone: microphone)
        }
        func call(_ speakers: [SpeakerInfo], mine: Bool = true) -> Analysis {
            let theirs = speakers.enumerated().map { Line(speaker: $1.id, start: Double($0 * 10 + 5), end: Double($0 * 10 + 8), text: "Hello.") }
            return Analysis(title: "Planning", startedAt: "2026-11-10T14:00:00.000Z", endedAt: "2026-11-10T14:30:00.000Z",
                            lines: (mine ? [Line(speaker: me, start: 0, end: 2, text: "Morning.")] : []) + theirs,
                            speakers: speakers, echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: voiceprintModel)
        }
        // A sure voice match, and a voice named during the call: saved under those names.
        #expect(everyoneAccountedFor(call([voice("A", " Jane Doe "), voice("B", "John Smith", .live)]), myName: "John Doe")
            == ["A": .name("Jane Doe"), "B": .name("John Smith")])
        // A match only good enough to suggest, a name guessed from the conversation, or none at all:
        // it would be "Voice N", so the call waits.
        #expect(everyoneAccountedFor(call([voice("A", "Jane Doe"), voice("B", "Jane Smith", score: 0.7)]), myName: "John Doe") == nil)
        #expect(everyoneAccountedFor(call([voice("A", "Jane Doe"), voice("B", "Jane Smith", .transcript)]), myName: "John Doe") == nil)
        #expect(everyoneAccountedFor(call([voice("A", "Jane Doe"), voice("B", nil)]), myName: "John Doe") == nil)
        #expect(everyoneAccountedFor(call([voice("A", " ", .live)]), myName: "John Doe") == nil)
        // You: with several people on your microphone, the voice recognised as you, which Who's who
        // starts merged into you; only as sure a match as anyone else's, though Who's who merges a
        // weaker one too.
        #expect(everyoneAccountedFor(call([voice("A", "Jane Doe"), voice("C", "john doe", score: 0.85, microphone: true)], mine: false), myName: "John Doe")
            == ["A": .name("Jane Doe"), "C": .merge(into: me)])
        #expect(everyoneAccountedFor(call([voice("A", "Jane Doe"), voice("C", "john doe", score: 0.65, microphone: true)], mine: false), myName: "John Doe") == nil)
        // Nobody heard but you: it waits, so Who's who's notice that no other voices were heard (the call
        // audio may not have been allowed) is seen. It goes by what that notice goes by.
        #expect(call([]).noOtherVoicesHeard && everyoneAccountedFor(call([]), myName: "John Doe") == nil)
        // A microphone several people were on, with no call audio, where the only voice told apart is
        // you, however sure: the room's voices may not have been told apart, so it waits to be checked,
        // though it has a card and Who's who doesn't say no other voices were heard.
        let onlyMe = call([voice("C", "John Doe", score: 0.95, microphone: true)], mine: false)
        #expect(!onlyMe.noOtherVoicesHeard && everyoneAccountedFor(onlyMe, myName: "John Doe") == nil)
        #expect(everyoneAccountedFor(call([voice("C", "John Doe", microphone: true), voice("D", "john doe", microphone: true)], mine: false), myName: "John Doe") == nil)
        // Someone else told apart on it, known for sure: saved, you merged into you.
        #expect(everyoneAccountedFor(call([voice("C", "John Doe", microphone: true), voice("D", "Jane Doe", microphone: true)], mine: false), myName: "John Doe")
            == ["C": .merge(into: me), "D": .name("Jane Doe")])
        // Nothing heard at all: it waits, so it can be checked.
        #expect(everyoneAccountedFor(call([], mine: false), myName: "John Doe") == nil)
    }

    /// A voice you named as two people during the call isn't saved as either with nobody checking: a
    /// call left to wait for Who's who waits, and one that's saved without it has "Voice 1", with no
    /// fingerprint under either name until one is chosen.
    @Test func aVoiceNamedAsTwoPeopleWaits() throws {
        let place = CarryOnTests.Place()
        defer { place.remove() }
        var both = Suggestion(name: "Jane Doe", how: .live, detail: "")
        both.alsoNamed = ["John Smith"]
        let rec = try place.recording("2026-11-10T14-00-00-000Z", from: "2026-11-10T14:00:00.000Z", to: "2026-11-10T14:30:00.000Z",
                                      lines: [Line(speaker: "A", start: 5, end: 8, text: "Hello.")],
                                      speakers: [SpeakerInfo(id: "A", seconds: 60, embedding: [1, 0], suggestion: both, quotes: [])])
        let analysis = try loadAnalysis(rec)
        #expect(analysis.speakers.first?.suggestion == both && both.startingName == "")
        #expect(everyoneAccountedFor(analysis, myName: "John Doe") == nil && suggestedDecisions(analysis) == ["A": .name("")])
        // Who's who saved as it opens, with neither name chosen.
        let rel = try place.save(place.config, rec, ["A": .name(both.startingName)])
        #expect(try Meetings(root: place.meetings).read(rel).transcript == "**[00:05] Voice 1:** Hello.\n")
        #expect(knownPeople(place.voiceprints).isEmpty)
        try place.save(place.config, rec, ["A": .name("John Smith")])
        #expect(knownPeople(place.voiceprints) == ["John Smith"])
    }

    /// A file that was imported has no microphone, so nobody in it is taken to be you: it's saved without
    /// stopping at Who's who only when each of its voices is someone Oatcake knows for sure, yours
    /// included. Saved as Who's who saves it, the voices are remembered and nothing waits to be named.
    @Test func anImportIsAccountedForByItsVoicesAlone() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-save-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        var config = Config.defaults()
        config.myName = "John Doe"
        config.outputDir = tmp.appendingPathComponent("Meetings").path
        config.keepAudio = true
        try FileManager.default.createDirectory(at: config.meetingsRoot, withIntermediateDirectories: true)
        let id = "2026-11-10T14-00-00-000Z"
        let dir = tmp.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let sure = { (name: String) in Suggestion(name: name, how: .voice, detail: "", score: 0.86) }
        var analysis = Analysis(title: "Interview", startedAt: "2026-11-10T14:00:00.000Z", endedAt: "2026-11-10T14:30:00.000Z",
                                lines: [Line(speaker: "A", start: 1, end: 4, text: "Thanks for coming."), Line(speaker: "B", start: 5, end: 8, text: "Glad to.")],
                                speakers: [SpeakerInfo(id: "A", seconds: 90, embedding: [1, 0], suggestion: sure("Jane Doe"), quotes: []),
                                           SpeakerInfo(id: "B", seconds: 60, embedding: [0, 1], suggestion: sure("John Doe"), quotes: [])],
                                echoLinesRemoved: 0, me: Analysis.Me(seconds: 0, quotes: []), warnings: [], embeddingModel: voiceprintModel)
        try encodeJSON(analysis).write(to: dir.appendingPathComponent("analysis.json"), atomically: true, encoding: .utf8)
        let rec = Recording(id: id, dir: dir, title: "Interview", folder: "", startedAt: Date(), state: .processed, imported: true)

        let decisions = try #require(everyoneAccountedFor(analysis, myName: config.myName))
        #expect(decisions == ["A": .name("Jane Doe"), "B": .merge(into: me)])
        let path = try saveMeeting(config, rec, decisions: decisions, folder: "", title: rec.title, data: tmp)
        let files = try Meetings(root: config.meetingsRoot).read(path)
        #expect(files.transcript.contains("**[00:01] Jane Doe:** Thanks for coming.\n\n**[00:05] John Doe:** Glad to."))
        #expect(files.meta.participants == ["Jane Doe", "John Doe"])
        #expect(Recordings.savedInfo(dir) == SavedInfo(meeting: path))
        #expect(Voiceprints.load(tmp.appendingPathComponent("voiceprints.json")).people.mapValues { $0.samples.map(\.embedding) }
            == ["Jane Doe": [[1, 0]], "John Doe": [[0, 1]]])

        // Your own voice not known in a file: it's one of the voices to name, so the file waits.
        analysis.speakers[1].suggestion = nil
        #expect(everyoneAccountedFor(analysis, myName: config.myName) == nil)
    }

    /// Two calls with the same title that started in the same minute are two meetings; saving one again reuses its own folder.
    @Test func sameMinuteCallsKeepTheirOwnFolders() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-save-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        var config = Config.defaults()
        config.outputDir = tmp.appendingPathComponent("Meetings").path
        try FileManager.default.createDirectory(at: config.meetingsRoot, withIntermediateDirectories: true)
        config.keepAudio = true
        config.llm = LlmConfig(model: LlmConfig.ownServer) // no endpoint: the model can't be reached
        func recording(_ id: String, at startedAt: String, saying text: String) throws -> Recording {
            let dir = tmp.appendingPathComponent(id)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let analysis = Analysis(title: "Call", startedAt: startedAt, endedAt: startedAt, lines: [Line(speaker: me, start: 1, end: 3, text: text)],
                                    speakers: [], echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: voiceprintModel)
            try encodeJSON(analysis).write(to: dir.appendingPathComponent("analysis.json"), atomically: true, encoding: .utf8)
            return Recording(id: id, dir: dir, title: "Call", folder: "", startedAt: Date(), state: .processed)
        }
        let transcript = { (path: String) in readText(config.meetingsRoot.appendingPathComponent(path).appendingPathComponent("transcript.md")) }

        let first = try saveMeeting(config, try recording("2026-11-10T14-00-10-000Z", at: "2026-11-10T14:00:10.000Z", saying: "First call."),
                                    decisions: [:], folder: "", data: tmp)
        let later = try recording("2026-11-10T14-00-45-000Z", at: "2026-11-10T14:00:45.000Z", saying: "Second call.")
        let second = try saveMeeting(config, later, decisions: [:], folder: "", data: tmp)
        #expect(second == first + " (2)")
        #expect(transcript(first).contains("First call."))
        #expect(transcript(second).contains("Second call."))

        let again = try saveMeeting(config, later, decisions: [:], folder: "", data: tmp)
        #expect(again == second)
        #expect(try FileManager.default.contentsOfDirectory(atPath: config.outputDir).count == 2)
    }

    /// meeting.json read as far as it can be: a key of the wrong type is left out and named, and the
    /// others are read, rather than the whole file counting as empty. A key Oatcake doesn't know can be
    /// anything. A file that isn't a JSON object can't be read at all; no file is no meeting.
    @Test func meetingJSONIsReadAsFarAsItCanBe() throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        try meetings.write("Weekly sync", .summary, "", meta: """
            {"title":"Weekly sync","recording":"call-a","participants":"John Doe, Jane Doe","length":"35 minutes",
             "carriedOn":[{"recording":"call-b","startedAt":"2026-11-10T15:10:00.000Z","at":2100}],"tags":null,"made by":{"tool":1}}
            """)
        let read = try #require(try readMeetingJSON(meetings.root.appendingPathComponent("Weekly sync"), in: meetings.root))
        #expect(read.unreadable == ["length", "participants"])
        #expect(read.meta.title == "Weekly sync" && read.meta.recordings == ["call-a", "call-b"] && read.meta.participants == nil && read.meta.tags == nil)
        try meetings.write("Fine", .summary, "", meta: #"{"title":"Fine","participants":["Jane Doe"]}"#)
        #expect(try readMeetingJSON(meetings.root.appendingPathComponent("Fine"), in: meetings.root)?.unreadable == [])
        for text in ["[\"Weekly sync\"]", "{\"title\": ", ""] {
            try meetings.write("Broken", .summary, "", meta: text)
            #expect(throws: meetingJSONUnreadable) { try readMeetingJSON(meetings.root.appendingPathComponent("Broken"), in: meetings.root) }
        }
        #expect(try readMeetingJSON(meetings.root.appendingPathComponent("Nothing here"), in: meetings.root) == nil)
    }

    /// A meeting's folder was named by a rule of its own before (it made a "\" a "-" and kept runs of
    /// spaces). A save that failed part-way then, and is tried again now, goes back into the meeting
    /// its first try wrote rather than making a second one; another call's meeting under that name
    /// is left alone.
    @Test func earlierNamesStillFound() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-save-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        var config = Config.defaults()
        config.outputDir = tmp.appendingPathComponent("Meetings").path
        try FileManager.default.createDirectory(at: config.meetingsRoot.appendingPathComponent("Team"), withIntermediateDirectories: true)
        func recording(_ id: String, at startedAt: String) throws -> Recording {
            let dir = tmp.appendingPathComponent(id)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let analysis = Analysis(title: "Call", startedAt: startedAt, endedAt: startedAt, lines: [Line(speaker: me, start: 1, end: 3, text: "Morning all.")],
                                    speakers: [], echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: voiceprintModel)
            try encodeJSON(analysis).write(to: dir.appendingPathComponent("analysis.json"), atomically: true, encoding: .utf8)
            return Recording(id: id, dir: dir, title: "Call", folder: "", startedAt: Date(), state: .processed)
        }
        let title = #"Q4 \ Q1  review"#
        let started = try #require(parseISO("2026-11-10T14:00:10.000Z"))
        let (now, then) = (meetingFolderName(title: title, startedAt: started), earlierMeetingFolderName(title: title, startedAt: started))
        #expect(now != then)
        let fm = FileManager.default
        // Saved under the name before (as that version would have), then saved again.
        let rec = try recording("2026-11-10T14-00-10-000Z", at: "2026-11-10T14:00:10.000Z")
        let first = try saveMeeting(config, rec, decisions: [:], folder: "Team", title: title)
        try fm.moveItem(at: config.meetingsRoot.appendingPathComponent(first), to: config.meetingsRoot.appendingPathComponent("Team/" + then))
        #expect(try saveMeeting(config, rec, decisions: [:], folder: "Team", title: title) == "Team/" + then)
        #expect(try fm.contentsOfDirectory(atPath: config.meetingsRoot.appendingPathComponent("Team").path) == [then])
        // Another call with the same title in the same minute has a meeting of its own.
        let other = try recording("2026-11-10T14-00-50-000Z", at: "2026-11-10T14:00:50.000Z")
        #expect(try saveMeeting(config, other, decisions: [:], folder: "Team", title: title) == "Team/" + now)
        // A first try that failed before it wrote meeting.json left only the transcript under the name
        // before: the save tried again goes into that folder, not into a second one beside it.
        try fm.createDirectory(at: config.meetingsRoot.appendingPathComponent("Clients"), withIntermediateDirectories: true)
        let partWritten = config.meetingsRoot.appendingPathComponent("Clients/" + then)
        try fm.createDirectory(at: partWritten, withIntermediateDirectories: true)
        try "**[00:01] John Doe:** Morning all.\n".write(to: partWritten.appendingPathComponent("transcript.md"), atomically: true, encoding: .utf8)
        #expect(try saveMeeting(config, rec, decisions: [:], folder: "Clients", title: title) == "Clients/" + then)
        #expect(try fm.contentsOfDirectory(atPath: config.meetingsRoot.appendingPathComponent("Clients").path) == [then])
    }

    /// A title too long for a folder's name with the date in front (see fittingName) is saved: its
    /// folder's name is cut to fit, never inside a character, and meeting.json keeps the whole title.
    /// Another call with it in the same minute is numbered, still within it.
    @Test func aLongTitleIsCutToFitItsFolder() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-save-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        var config = Config.defaults()
        config.outputDir = tmp.appendingPathComponent("Meetings").path
        try FileManager.default.createDirectory(at: config.meetingsRoot, withIntermediateDirectories: true)
        func recording(_ id: String, at startedAt: String) throws -> Recording {
            let dir = tmp.appendingPathComponent(id)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let analysis = Analysis(title: "Call", startedAt: startedAt, endedAt: startedAt, lines: [Line(speaker: me, start: 1, end: 3, text: "Morning all.")],
                                    speakers: [], echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: voiceprintModel)
            try encodeJSON(analysis).write(to: dir.appendingPathComponent("analysis.json"), atomically: true, encoding: .utf8)
            return Recording(id: id, dir: dir, title: "Call", folder: "", startedAt: Date(), state: .processed)
        }
        let title = String(repeating: "Quarterly planning with Jane Smith and Jane Doe at the café 👍🏽 ", count: 5).trimmed
        let first = try saveMeeting(config, try recording("2026-11-10T14-00-10-000Z", at: "2026-11-10T14:00:10.000Z"), decisions: [:], folder: "Team", title: title, data: tmp)
        let second = try saveMeeting(config, try recording("2026-11-10T14-00-45-000Z", at: "2026-11-10T14:00:45.000Z"), decisions: [:], folder: "Team", title: title, data: tmp)
        let names = [first, second].map { ($0 as NSString).lastPathComponent }
        #expect(names.allSatisfy { $0.utf8.count <= 255 && $0.utf8.count > 245 } && names[1].hasSuffix(" (2)"))
        #expect(title.hasPrefix(withoutFolderDate(names[0])) && title.hasPrefix(String(withoutFolderDate(names[1]).dropLast(4))))
        #expect(try Meetings(root: config.meetingsRoot).read(first).meta.title == title)
    }

    /// The title and folder chosen in review are the ones saved, and a long turn is split at pauses.
    @Test func savesUnderTheReviewedTitleInShorterParagraphs() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-save-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        var config = Config.defaults()
        config.myName = "John Doe"
        config.outputDir = tmp.appendingPathComponent("Meetings").path
        try FileManager.default.createDirectory(at: config.meetingsRoot, withIntermediateDirectories: true)
        config.keepAudio = true
        let dir = tmp.appendingPathComponent("rec")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // One person talking for 80 s in ten-second stretches with half-second pauses, then a reply.
        let turn = (0..<8).map { Line(speaker: "A", start: Double($0) * 10, end: Double($0) * 10 + 9.5, text: "Part \($0 + 1).") }
        let analysis = Analysis(title: "Call", startedAt: "2026-11-10T14:00:00.000Z", endedAt: "2026-11-10T14:02:00.000Z",
                                lines: turn + [Line(speaker: me, start: 82, end: 84, text: "Thanks.")],
                                speakers: [SpeakerInfo(id: "A", seconds: 76, embedding: nil, suggestion: nil, quotes: [])],
                                echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: voiceprintModel)
        try encodeJSON(analysis).write(to: dir.appendingPathComponent("analysis.json"), atomically: true, encoding: .utf8)
        let rec = Recording(id: "2026-11-10T14-00-00-000Z", dir: dir, title: "Call", folder: "", startedAt: Date(), state: .processed)

        let path = try saveMeeting(config, rec, decisions: ["A": .name("Jane Doe")], folder: "Clients/Acme", title: "  Acme kickoff ", data: tmp)
        #expect(path.hasPrefix("Clients/Acme/") && path.hasSuffix(" Acme kickoff"))
        let files = try Meetings(root: config.meetingsRoot).read(path)
        #expect(files.meta.title == "Acme kickoff")
        let paragraphs = parseTranscript(files.transcript)
        #expect(paragraphs.map(\.speaker) == ["Jane Doe", "Jane Doe", "Jane Doe", "John Doe"])
        #expect(paragraphs.map(\.stamp) == ["00:00", "00:30", "01:00", "01:22"])
        #expect(paragraphs[0].text == "Part 1. Part 2. Part 3.")
    }

    /// A call that was paused: what's either side of a pause stays in two paragraphs, and its length
    /// is what was recorded, not its end minus its start.
    @Test func aPausedCallKeepsItsPausesApart() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-save-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        var config = Config.defaults()
        config.myName = "John Doe"
        config.outputDir = tmp.appendingPathComponent("Meetings").path
        try FileManager.default.createDirectory(at: config.meetingsRoot, withIntermediateDirectories: true)
        // Forty minutes of silence isn't made into an .m4a.
        config.keepAudio = false
        let dir = tmp.appendingPathComponent("rec")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // 60 minutes by the clock, 20 of them paused: 40 minutes recorded. The pause was 600 s into the
        // microphone's track, which starts 2 s into the recording, and 601 s into the call's, which
        // starts 1 s in: both at 602 s in the recording. Jane's two lines either side of it are 1 s apart.
        try encodeJSON(RecorderMeta(startedAt: "2026-11-10T14:00:00.000Z", endedAt: "2026-11-10T15:00:00.000Z", micOffset: 2, systemOffset: 1,
                                    micPauses: [600], systemPauses: [601]))
            .write(to: dir.appendingPathComponent(RecorderFile.meta), atomically: true, encoding: .utf8)
        for (name, seconds) in [(RecorderFile.micTrack, 2398.0), (RecorderFile.systemTrack, 2399.0)] {
            FileManager.default.createFile(atPath: dir.appendingPathComponent(name).path, contents: Data(count: Int(seconds * Double(sampleRate)) * 2))
        }
        let lines = [Line(speaker: "A", start: 590, end: 601.8, text: "So the launch moves to"), Line(speaker: "A", start: 602.8, end: 606, text: "Thursday, then."),
                     Line(speaker: "A", start: 606.5, end: 609, text: "Agreed.")]
        let analysis = Analysis(title: "Call", startedAt: "2026-11-10T14:00:00.000Z", endedAt: "2026-11-10T15:00:00.000Z", lines: lines,
                                speakers: [SpeakerInfo(id: "A", seconds: 19, embedding: nil, suggestion: nil, quotes: [])],
                                echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: voiceprintModel)
        try encodeJSON(analysis).write(to: dir.appendingPathComponent("analysis.json"), atomically: true, encoding: .utf8)
        let rec = Recording(id: "2026-11-10T14-00-00-000Z", dir: dir, title: "Call", folder: "", startedAt: Date(), state: .processed)

        let path = try saveMeeting(config, rec, decisions: ["A": .name("Jane Doe")], folder: "", data: tmp)
        let files = try Meetings(root: config.meetingsRoot).read(path)
        // The pause splits the first two lines; the last two, after it, are one paragraph as before.
        #expect(parseTranscript(files.transcript).map(\.text) == ["So the launch moves to", "Thursday, then. Agreed."])
        #expect(files.meta.length == 2400)
        // Both tracks' are at the one moment in the meeting, for its transcript to be regenerated by.
        #expect(files.meta.pauses == [602])

        // Not paused: no length is written, and the clock's is used.
        try encodeJSON(RecorderMeta(startedAt: "2026-11-10T14:00:00.000Z", endedAt: "2026-11-10T15:00:00.000Z", micOffset: 2, systemOffset: 1))
            .write(to: dir.appendingPathComponent(RecorderFile.meta), atomically: true, encoding: .utf8)
        let again = try saveMeeting(config, with(rec) { $0.id = "2026-11-10T14-00-00-001Z" }, decisions: ["A": .name("Jane Doe")], folder: "", data: tmp)
        let unpaused = try Meetings(root: config.meetingsRoot).read(again)
        #expect(unpaused.meta.length == nil && unpaused.meta.pauses == nil)
        #expect(parseTranscript(unpaused.transcript).map(\.text) == ["So the launch moves to Thursday, then. Agreed."])
    }

    @Test func noParagraphAcrossAPause() {
        let lines = [Line(speaker: "A", start: 0, end: 4, text: "One."), Line(speaker: "A", start: 5, end: 8, text: "Two."), Line(speaker: "A", start: 9, end: 10, text: "Three.")]
        #expect(mergeRuns(lines).map(\.text) == ["One. Two. Three."])
        #expect(mergeRuns(lines, pauses: [4.5]).map(\.text) == ["One.", "Two. Three."])
        // A pause just inside the end of a line, or the start of the next, is still between them.
        #expect(mergeRuns(lines, pauses: [3.7]).map(\.text) == ["One.", "Two. Three."])
        #expect(mergeRuns(lines, pauses: [8.6]).map(\.text) == ["One. Two.", "Three."])
        // One well inside a line isn't between it and the next.
        #expect(mergeRuns(lines, pauses: [2]).map(\.text) == ["One. Two. Three."])
    }

    /// A voice merged into one that's left out goes with it: neither is in the meeting, and neither is remembered.
    @Test func mergedIntoALeftOutVoice() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-save-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let recDir = tmp.appendingPathComponent("rec"), root = tmp.appendingPathComponent("Meetings"), voiceprints = tmp.appendingPathComponent("voiceprints.json")
        try FileManager.default.createDirectory(at: recDir, withIntermediateDirectories: true)
        let speaker = { (id: String, seconds: Double, embedding: [Float]) in SpeakerInfo(id: id, seconds: seconds, embedding: embedding, suggestion: nil, quotes: []) }
        let analysis = Analysis(title: "Catch-up", startedAt: "2026-11-10T14:00:00.000Z", endedAt: "2026-11-10T14:25:00.000Z",
                                lines: [Line(speaker: me, start: 1, end: 2, text: "Shall we start?"), Line(speaker: "A", start: 10, end: 12, text: "Table for two."),
                                        Line(speaker: "B", start: 20, end: 22, text: "By the window."), Line(speaker: "C", start: 30, end: 32, text: "Yes, go ahead.")],
                                speakers: [speaker("A", 300, [1, 0]), speaker("B", 45, [0, 1]), speaker("C", 60, [1, 1])],
                                echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: voiceprintModel)
        try encodeJSON(analysis).write(to: recDir.appendingPathComponent("analysis.json"), atomically: true, encoding: .utf8)
        var config = Config.defaults()
        config.myName = "John Doe"
        config.outputDir = root.path
        try FileManager.default.createDirectory(at: config.meetingsRoot, withIntermediateDirectories: true)
        let rec = Recording(id: "2026-11-10T14-00-00-000Z", dir: recDir, title: "Catch-up", folder: "", startedAt: Date(), state: .processed)

        // A isn't on the call, and B is A again.
        let saved = try saveMeeting(config, rec, decisions: ["A": .ignore, "B": .merge(into: "A"), "C": .name("Jane Doe")],
                                    folder: "", data: tmp)
        let out = root.appendingPathComponent(saved)
        let transcript = readText(out.appendingPathComponent("transcript.md"))
        #expect(!transcript.contains("Table for two.") && !transcript.contains("By the window."))
        #expect(transcript.contains("**[00:30] Jane Doe:** Yes, go ahead."))
        let meta = try readJSON(MeetingMeta.self, out.appendingPathComponent("meeting.json"))
        #expect(meta.participants == ["John Doe", "Jane Doe"])
        #expect(Array(Voiceprints.load(voiceprints).people.keys) == ["Jane Doe"])
    }

    /// A voice confirmed under the name the invite has for someone gives that person the invite's
    /// address: whatever the case and spaces, never for a name nobody checked, for you, or for someone
    /// who isn't on the invite. It's kept in voiceprints.json and not in the meeting.
    @Test func emailsComeFromTheInvite() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-save-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let root = tmp.appendingPathComponent("Meetings"), voiceprints = tmp.appendingPathComponent("voiceprints.json")
        var config = Config.defaults()
        config.myName = "John Doe"
        config.outputDir = root.path
        try FileManager.default.createDirectory(at: config.meetingsRoot, withIntermediateDirectories: true)
        let speaker = { (id: String, seconds: Double, embedding: [Float]) in SpeakerInfo(id: id, seconds: seconds, embedding: embedding, suggestion: nil, quotes: []) }
        func recording(_ id: String, invite: [String: String]?) throws -> Recording {
            let dir = tmp.appendingPathComponent(id)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let analysis = Analysis(title: "Planning", startedAt: "2026-11-10T14:00:00.000Z", endedAt: "2026-11-10T14:25:00.000Z",
                                    lines: [Line(speaker: me, start: 1, end: 2, text: "Shall we start?"), Line(speaker: "A", start: 10, end: 12, text: "Yes.")],
                                    speakers: [speaker("A", 300, [1, 0]), speaker("B", 60, [0, 1]), speaker("C", 50, [1, 1]), speaker("D", 45, [0, 0]),
                                               speaker("E", 40, [1, 0]), speaker("F", 10, [0, 1])],
                                    echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: voiceprintModel)
            try encodeJSON(analysis).write(to: dir.appendingPathComponent("analysis.json"), atomically: true, encoding: .utf8)
            return Recording(id: id, dir: dir, title: "Planning", folder: "", attendees: invite.map { Array($0.keys) }, attendeeEmails: invite,
                             startedAt: Date(), state: .processed)
        }
        let emails = { Dictionary(uniqueKeysWithValues: knownVoices(voiceprints).map { ($0.name, $0.email) }) }
        let invite = ["Jane Doe ": " Jane.Doe@example.com", "Joe Bloggs": "Boardroom", "John Doe": "john.doe@example.com",
                      "Richard Roe": "richard.roe@example.com", "John Smith": "john.smith@example.com"]
        // A is Jane (typed in lower case), B has no real address on the invite, C isn't on it, D is
        // several people, E was given your own name, and F said too little to be remembered at all.
        let decisions: [String: Decision] = ["A": .name("jane doe"), "B": .name("Joe Bloggs"), "C": .name("Jane Smith"), "D": .mixed,
                                             "E": .name("John Doe"), "F": .name("Richard Roe")]

        // Saved without checking who's who: nobody is remembered, and no address is kept.
        let first = try recording("2026-11-10T14-00-00-000Z", invite: invite)
        try saveMeeting(config, first, decisions: decisions, folder: "", unchecked: true, data: tmp)
        #expect(emails().isEmpty)

        let saved = try saveMeeting(config, first, decisions: decisions, folder: "", data: tmp)
        #expect(emails() == ["jane doe": "Jane.Doe@example.com", "Joe Bloggs": nil, "Jane Smith": nil, "John Doe": nil])
        // Nothing of an address is in the meeting.
        let out = root.appendingPathComponent(saved)
        for name in try FileManager.default.contentsOfDirectory(atPath: out.path) {
            #expect(!readText(out.appendingPathComponent(name)).lowercased().contains("example.com"), "\(name) has an email address in it")
        }

        // A later call with no invite, or one that doesn't list them, leaves the address alone.
        try saveMeeting(config, try recording("2026-11-11T14-00-00-000Z", invite: nil), decisions: decisions, folder: "", data: tmp)
        try saveMeeting(config, try recording("2026-11-12T14-00-00-000Z", invite: ["Jane Smith": ""]), decisions: decisions, folder: "", data: tmp)
        #expect(emails()["jane doe"] == "Jane.Doe@example.com" && emails()["Jane Smith"] == .some(nil))
        // One that has another address for them: the newer one replaces it, once it has been checked.
        let later = try recording("2026-11-13T14-00-00-000Z", invite: ["Jane Doe": "jane@example.org", "Jane Smith": "jane.smith@example.com"])
        try saveMeeting(config, later, decisions: decisions, folder: "", unchecked: true, data: tmp)
        #expect(emails()["jane doe"] == "Jane.Doe@example.com")
        try saveMeeting(config, later, decisions: decisions, folder: "", data: tmp)
        #expect(emails() == ["jane doe": "jane@example.org", "Joe Bloggs": nil, "Jane Smith": "jane.smith@example.com", "John Doe": nil])

        // Spelt otherwise than on the invite, with other accents or a note in brackets, it's still the
        // person invited. An invite with two addresses for one name, however it's spelt (a call
        // recorded before those were left out has both), gives neither, and one name given to two
        // voices on the call doesn't say whose the address is.
        func given(_ day: String, _ invite: [String: String], _ a: String, _ b: String = "Joe Bloggs") throws -> [String?] {
            try saveMeeting(config, try recording("2026-11-\(day)T14-00-00-000Z", invite: invite), decisions: ["A": .name(a), "B": .name(b)], folder: "", data: tmp)
            return [emails()[a] ?? nil, emails()[b] ?? nil]
        }
        #expect(try given("14", ["José Doe": "jose@example.com"], "Jose Doe") == ["jose@example.com", nil])
        #expect(try given("15", ["Richard Roe": "richard.roe@example.com"], "Richard Roe (Acme)") == ["richard.roe@example.com", nil])
        #expect(try given("16", ["Jöhn Smith": "js@example.com", "John Smith": "js@example.org"], "John Smith") == [nil, nil])
        #expect(try given("17", ["Jane Roe": "jane.roe@example.com"], "Jane Roe", "Jane Roe (Acme)") == [nil, nil])
    }

    /// A voice named in other capitals or accents than Oatcake knows that person by, or with space
    /// around the name, is kept with their other fingerprints: under a spelling of its own it would
    /// be a second person with the same voice, and the next call would be recognised as neither. The
    /// meeting says the name as it was typed. A note in brackets is someone else, kept apart.
    @Test func aVoiceIsKeptUnderTheSpellingItHas() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-save-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let root = tmp.appendingPathComponent("Meetings"), voiceprints = tmp.appendingPathComponent("voiceprints.json")
        var config = Config.defaults()
        config.myName = "John Doe"
        config.outputDir = root.path
        try FileManager.default.createDirectory(at: config.meetingsRoot, withIntermediateDirectories: true)
        // Made-up fingerprints: the score between two is the cosine of the angle between them.
        let unit = { (degrees: Double) -> [Float] in [Float(cos(degrees * .pi / 180)), Float(sin(degrees * .pi / 180))] }
        func recording(_ id: String, voice: [Float], invite: [String: String]? = nil) throws -> Recording {
            let dir = tmp.appendingPathComponent(id)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let analysis = Analysis(title: "Planning", startedAt: "2026-11-10T14:00:00.000Z", endedAt: "2026-11-10T14:25:00.000Z",
                                    lines: [Line(speaker: me, start: 1, end: 2, text: "Shall we start?"), Line(speaker: "A", start: 10, end: 12, text: "Yes.")],
                                    speakers: [SpeakerInfo(id: "A", seconds: 300, embedding: voice, suggestion: nil, quotes: [])],
                                    echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: voiceprintModel)
            try encodeJSON(analysis).write(to: dir.appendingPathComponent("analysis.json"), atomically: true, encoding: .utf8)
            return Recording(id: id, dir: dir, title: "Planning", folder: "", attendees: invite.map { Array($0.keys) }, attendeeEmails: invite,
                             startedAt: Date(), state: .processed)
        }
        // What the next call's voice is recognised as, as a call's voices are matched: against everyone but you.
        func nextCall() -> String? { Voiceprints.load(voiceprints).without(you: config.myName).match(unit(5))?.name }

        try saveMeeting(config, try recording("2026-11-10T14-00-00-000Z", voice: unit(0)), decisions: ["A": .name("Jane Doe")], folder: "", data: tmp)
        #expect(nextCall() == "Jane Doe")

        let lowerCase = try saveMeeting(config, try recording("2026-11-11T14-00-00-000Z", voice: unit(10), invite: ["Jane Doe": "jane.doe@example.com"]),
                                        decisions: ["A": .name("jane doe")], folder: "", data: tmp)
        try saveMeeting(config, try recording("2026-11-12T14-00-00-000Z", voice: unit(8)), decisions: ["A": .name("Jané Doe")], folder: "", data: tmp)
        try saveMeeting(config, try recording("2026-11-13T14-00-00-000Z", voice: unit(2)), decisions: ["A": .name(" Jane Doe ")], folder: "", data: tmp)
        let people = Voiceprints.load(voiceprints).people
        #expect(Array(people.keys) == ["Jane Doe"])
        #expect(people["Jane Doe"]?.samples.map(\.embedding) == [unit(0), unit(10), unit(8), unit(2)])
        #expect(nextCall() == "Jane Doe")
        // The address the invite has for them goes to the person, however the name was typed.
        #expect(people["Jane Doe"]?.email == "jane.doe@example.com")
        // The meeting keeps the name as typed: the People page counts it as the same person either way.
        let files = try Meetings(root: config.meetingsRoot).read(lowerCase)
        #expect(files.transcript.contains("**[00:10] jane doe:** Yes.") && files.meta.participants == ["John Doe", "jane doe"])

        // A note in brackets after the name is another person of that name, with a voice of their own.
        try saveMeeting(config, try recording("2026-11-14T14-00-00-000Z", voice: unit(90)), decisions: ["A": .name("Jane Doe (Acme)")], folder: "", data: tmp)
        let apart = Voiceprints.load(voiceprints).people
        #expect(Set(apart.keys) == ["Jane Doe", "Jane Doe (Acme)"])
        #expect(apart["Jane Doe"]?.samples.count == 4 && apart["Jane Doe (Acme)"]?.samples.map(\.embedding) == [unit(90)])
        #expect(nextCall() == "Jane Doe")
    }

    /// What review decided for each voice is what's saved: merged into another, several people, or left out.
    @Test func mergedMixedAndIgnoredVoices() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-save-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let recDir = tmp.appendingPathComponent("rec"), root = tmp.appendingPathComponent("Meetings"), voiceprints = tmp.appendingPathComponent("voiceprints.json")
        try FileManager.default.createDirectory(at: recDir, withIntermediateDirectories: true)
        let speaker = { (id: String, seconds: Double, embedding: [Float]?) in SpeakerInfo(id: id, seconds: seconds, embedding: embedding, suggestion: nil, quotes: []) }
        let analysis = Analysis(title: "Planning", startedAt: "2026-11-10T14:00:00.000Z", endedAt: "2026-11-10T14:25:00.000Z",
                                lines: [Line(speaker: me, start: 1, end: 2, text: "Shall we start?"), Line(speaker: "A", start: 10, end: 12, text: "Yes."),
                                        Line(speaker: "B", start: 20, end: 22, text: "Still me."), Line(speaker: "C", start: 30, end: 32, text: "We agree."),
                                        Line(speaker: "D", start: 40, end: 42, text: "Hold music."), Line(speaker: "E", start: 50, end: 52, text: "And me.")],
                                speakers: [speaker("A", 300, [1, 0]), speaker("B", 45, [0, 1]), speaker("C", 60, [1, 1]), speaker("D", 50, [0, 0]), speaker("E", 40, [1, 0])],
                                echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: voiceprintModel)
        try encodeJSON(analysis).write(to: recDir.appendingPathComponent("analysis.json"), atomically: true, encoding: .utf8)
        // The call's notes come from the recording's own folder.
        try encodeJSON([Note(at: nil, text: "Agenda"), Note(at: 65, text: "Budget agreed")]).write(to: recDir.appendingPathComponent("notes.json"), atomically: true, encoding: .utf8)
        var config = Config.defaults()
        config.myName = "John Doe"
        config.outputDir = root.path
        try FileManager.default.createDirectory(at: config.meetingsRoot, withIntermediateDirectories: true)
        let rec = Recording(id: "2026-11-10T14-00-00-000Z", dir: recDir, title: "Planning", folder: "", startedAt: Date(), state: .processed)

        // B is A again; C is several people; D isn't anyone; E was left unnamed.
        let saved = try saveMeeting(config, rec, decisions: ["A": .name("Jane Doe"), "B": .merge(into: "A"), "C": .mixed, "D": .ignore, "E": .name(" ")],
                                    folder: "Team", data: tmp)
        let out = root.appendingPathComponent(saved)
        let transcript = readText(out.appendingPathComponent("transcript.md"))
        #expect(transcript.contains("**[00:10] Jane Doe:** Yes.") && transcript.contains("**[00:20] Jane Doe:** Still me."))
        #expect(transcript.contains("**[00:30] Several people:** We agree."))
        #expect(!transcript.contains("Hold music."))
        #expect(transcript.contains("**[00:50] Voice 5:** And me."))
        let meta = try readJSON(MeetingMeta.self, out.appendingPathComponent("meeting.json"))
        #expect(meta.participants == ["John Doe", "Jane Doe", "Voice 5"])
        #expect(readText(out.appendingPathComponent("notes.md")) == "- Agenda\n- [01:05] Budget agreed\n")
        // Only a named person is remembered, by the voice they said most with.
        let people = Voiceprints.load(voiceprints).people
        #expect(Array(people.keys) == ["Jane Doe"] && people["Jane Doe"]?.samples.map(\.embedding) == [[1, 0]])
        // The audio goes unless it's being kept; the folder itself is tidySaved's to clear.
        #expect(FileManager.default.fileExists(atPath: recDir.appendingPathComponent("saved.json").path))
    }

    /// Saved straight after the call (After a call), a meeting has the voices Oatcake recognised under
    /// their names and every other voice as "Voice N", whatever the model guessed, and remembers no
    /// voices. Naming them later rewrites it where it is now, under the title it has now, with the new
    /// names put into its summary and to-dos and your notes left alone.
    @Test func savedUncheckedThenNamedLater() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("oatcake-save-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        let recordings = tmp.appendingPathComponent("recordings"), root = tmp.appendingPathComponent("Meetings")
        let voiceprints = tmp.appendingPathComponent("voiceprints.json")
        let id = "2026-11-10T14-00-00-000Z"
        let recDir = recordings.appendingPathComponent(id)
        try fm.createDirectory(at: recDir.appendingPathComponent("clips"), withIntermediateDirectories: true)
        try #"{"title":"Planning","folder":"Team","startedAt":"2026-11-10T14:00:00.000Z"}"#.write(to: recDir.appendingPathComponent("call.json"), atomically: true, encoding: .utf8)
        try Data([1, 2]).write(to: recDir.appendingPathComponent("system.pcm"))
        try Data([1]).write(to: recDir.appendingPathComponent("clips/A-1.wav"))
        let suggested = { (name: String, how: Suggestion.How) in Suggestion(name: name, how: how, detail: "", score: how == .voice ? 0.9 : nil) }
        let analysis = Analysis(title: "Planning", startedAt: "2026-11-10T14:00:00.000Z", endedAt: "2026-11-10T14:25:00.000Z",
                                lines: [Line(speaker: me, start: 1, end: 2, text: "Shall we start?"), Line(speaker: "A", start: 10, end: 12, text: "Yes."),
                                        Line(speaker: "B", start: 20, end: 22, text: "Agreed."), Line(speaker: "C", start: 30, end: 32, text: "Me too.")],
                                speakers: [SpeakerInfo(id: "A", seconds: 300, embedding: [1, 0], suggestion: suggested("Jane Doe", .voice), quotes: []),
                                           SpeakerInfo(id: "B", seconds: 60, embedding: [0, 1], suggestion: suggested("Jane", .transcript), quotes: []),
                                           SpeakerInfo(id: "C", seconds: 45, embedding: [1, 1], suggestion: nil, quotes: [])],
                                echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: voiceprintModel)
        try encodeJSON(analysis).write(to: recDir.appendingPathComponent("analysis.json"), atomically: true, encoding: .utf8)
        try encodeJSON([Note(at: 65, text: "Budget agreed")]).write(to: recDir.appendingPathComponent("notes.json"), atomically: true, encoding: .utf8)
        var config = Config.defaults()
        config.myName = "John Doe"
        config.outputDir = root.path
        try FileManager.default.createDirectory(at: config.meetingsRoot, withIntermediateDirectories: true)
        let rec = try #require(Recordings.get(id, recordings: recordings))

        // Recognised by voice: named. Guessed from the conversation, or not at all: a number.
        #expect(suggestedDecisions(analysis) == ["A": .name("Jane Doe"), "B": .name(""), "C": .name("")])
        // A voice match that's only good enough to suggest in review names nobody here, and neither
        // does one from an analysis that kept no score.
        var unsure = analysis
        unsure.speakers[0].suggestion?.score = 0.64
        #expect(suggestedDecisions(unsure)["A"] == .name(""))
        unsure.speakers[0].suggestion?.score = nil
        #expect(suggestedDecisions(unsure)["A"] == .name(""))
        // A voice you named during the call is named: you said who it was.
        var named = analysis
        named.speakers[1].suggestion = suggested("John Smith", .live)
        #expect(suggestedDecisions(named)["B"] == .name("John Smith"))
        let saved = try saveMeeting(config, rec, decisions: suggestedDecisions(analysis), folder: "Team", title: rec.title,
                                    unchecked: true, data: tmp)
        let meetings = Meetings(root: root)
        #expect(try meetings.read(saved).transcript.contains("**[00:10] Jane Doe:** Yes.\n\n**[00:20] Voice 2:** Agreed.\n\n**[00:30] Voice 3:** Me too."))
        #expect(Recordings.savedInfo(recDir)?.names == ["A": "Jane Doe", "B": "Voice 2", "C": "Voice 3"])
        #expect(try meetings.read(saved).meta.recording == id)
        // Nobody checked these names, so no voice is remembered; the clips stay to be played, the tracks go.
        #expect(Voiceprints.load(voiceprints).people.isEmpty)
        #expect(fm.fileExists(atPath: recDir.appendingPathComponent("clips/A-1.wav").path))
        #expect(!fm.fileExists(atPath: recDir.appendingPathComponent("system.pcm").path))
        #expect(Recordings.unchecked(recordings: recordings).map(\.id) == [id])
        // Clearing away saved recordings leaves this one: its voices can still be named.
        Recordings.tidySaved(meetingsRoot: root, recordings: recordings)
        #expect(fm.fileExists(atPath: recDir.appendingPathComponent("analysis.json").path))

        // Meanwhile: summarised, retitled (so moved), and its notes and to-dos edited.
        try meetings.write(saved, .summary, "## Budget\n- Voice 2 and Voice 3 agreed it. Jane and Voice 30 weren't there.\n\n## Your notes\n\n- Voice 2 sounded unsure\n")
        try meetings.write(saved, .todo, "- [ ] Send the figures — Voice 3\n")
        let moved = try meetings.retitle(saved, to: "Budget planning")
        try meetings.write(moved, .notes, "- My own edit\n")

        // Named: B is Jane Smith, C is Jane Doe again.
        let rec2 = try #require(Recordings.get(id, recordings: recordings))
        #expect(Recordings.meetingPath(rec2, meetingsRoot: root) == moved)
        let updated = try saveMeeting(config, rec2, decisions: ["A": .name("Jane Doe"), "B": .name("Jane Smith"), "C": .merge(into: "A")],
                                      folder: "", into: moved, data: tmp)
        #expect(updated == moved)
        let files = try meetings.read(moved)
        #expect(files.transcript.contains("**[00:20] Jane Smith:** Agreed.\n\n**[00:30] Jane Doe:** Me too."))
        // Each number was one voice, so it's swapped exactly; a "Jane" who was only talked about is left
        // alone, and so is the summary's copy of your notes, as notes.md is.
        #expect(files.summary == "## Budget\n- Jane Smith and Jane Doe agreed it. Jane and Voice 30 weren't there.\n\n## Your notes\n\n- Voice 2 sounded unsure\n")
        #expect(files.todo == "- [ ] Send the figures — Jane Doe\n")
        #expect(files.notes == "- My own edit\n")
        #expect(files.meta.title == "Budget planning" && files.meta.participants == ["John Doe", "Jane Doe", "Jane Smith"])
        // Checked now: the named voices are remembered, and the working folder can go.
        #expect(Set(Voiceprints.load(voiceprints).people.keys) == ["Jane Doe", "Jane Smith"])
        #expect(Recordings.unchecked(recordings: recordings).isEmpty)
        Recordings.tidySaved(meetingsRoot: root, recordings: recordings)
        #expect(!fm.fileExists(atPath: recDir.path))
    }

    /// Keep as is: the meeting stays as it was saved, and its recording is cleared away like any other.
    @Test func uncheckedKeptAsIs() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("oatcake-save-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        let recordings = tmp.appendingPathComponent("recordings"), root = tmp.appendingPathComponent("Meetings")
        let id = "2026-11-10T15-00-00-000Z"
        let recDir = recordings.appendingPathComponent(id)
        try fm.createDirectory(at: recDir, withIntermediateDirectories: true)
        try #"{"title":"Sync","startedAt":"2026-11-10T15:00:00.000Z"}"#.write(to: recDir.appendingPathComponent("call.json"), atomically: true, encoding: .utf8)
        let analysis = Analysis(title: "Sync", startedAt: "2026-11-10T15:00:00.000Z", endedAt: "2026-11-10T15:10:00.000Z",
                                lines: [Line(speaker: "A", start: 1, end: 2, text: "Hi.")],
                                speakers: [SpeakerInfo(id: "A", seconds: 40, embedding: nil, suggestion: nil, quotes: [])],
                                echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: voiceprintModel)
        try encodeJSON(analysis).write(to: recDir.appendingPathComponent("analysis.json"), atomically: true, encoding: .utf8)
        var config = Config.defaults()
        config.outputDir = root.path
        try FileManager.default.createDirectory(at: config.meetingsRoot, withIntermediateDirectories: true)
        let rec = try #require(Recordings.get(id, recordings: recordings))
        let saved = try saveMeeting(config, rec, decisions: suggestedDecisions(analysis), folder: "", unchecked: true, data: tmp)
        try Recordings.markChecked(rec)
        #expect(Recordings.unchecked(recordings: recordings).isEmpty)
        #expect(Recordings.savedInfo(recDir) == SavedInfo(meeting: saved))
        Recordings.tidySaved(meetingsRoot: root, recordings: recordings)
        #expect(!fm.fileExists(atPath: recDir.path))
        #expect(try Meetings(root: root).read(saved).transcript.contains("Voice 1:** Hi."))
    }

    /// Two voices recognised as the same person, and so saved under one name, that turn out to be two
    /// people: the transcript knows which is which, but a sentence in the summary doesn't, so that name
    /// is left there. A voice left with its name isn't touched either.
    @Test func oneNameForTwoVoicesIsLeftInTheSummary() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("oatcake-save-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        let recordings = tmp.appendingPathComponent("recordings"), root = tmp.appendingPathComponent("Meetings")
        let id = "2026-11-10T16-00-00-000Z"
        let recDir = recordings.appendingPathComponent(id)
        try fm.createDirectory(at: recDir, withIntermediateDirectories: true)
        try #"{"title":"Sync","startedAt":"2026-11-10T16:00:00.000Z"}"#.write(to: recDir.appendingPathComponent("call.json"), atomically: true, encoding: .utf8)
        let voice = { (id: String, name: String) in SpeakerInfo(id: id, seconds: 60, embedding: nil, suggestion: Suggestion(name: name, how: .voice, detail: "", score: 0.9), quotes: []) }
        let analysis = Analysis(title: "Sync", startedAt: "2026-11-10T16:00:00.000Z", endedAt: "2026-11-10T16:10:00.000Z",
                                lines: [Line(speaker: "A", start: 1, end: 2, text: "Hi."), Line(speaker: "B", start: 5, end: 6, text: "Hello."),
                                        Line(speaker: "C", start: 9, end: 10, text: "Morning.")],
                                speakers: [voice("A", "Jane Doe"), voice("B", "Jane Doe"), voice("C", "Jane Smith")],
                                echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: voiceprintModel)
        try encodeJSON(analysis).write(to: recDir.appendingPathComponent("analysis.json"), atomically: true, encoding: .utf8)
        var config = Config.defaults()
        config.outputDir = root.path
        try FileManager.default.createDirectory(at: config.meetingsRoot, withIntermediateDirectories: true)
        let rec = try #require(Recordings.get(id, recordings: recordings))
        let saved = try saveMeeting(config, rec, decisions: suggestedDecisions(analysis), folder: "", unchecked: true, data: tmp)
        let meetings = Meetings(root: root)
        try meetings.write(saved, .summary, "Jane Doe opened. Jane Smith agreed.\n")

        try saveMeeting(config, try #require(Recordings.get(id, recordings: recordings)),
                        decisions: ["A": .name("Jane Doe"), "B": .name("John Smith"), "C": .name("Jane Smith")], folder: "", into: saved, data: tmp)
        let files = try meetings.read(saved)
        #expect(files.transcript.contains("**[00:01] Jane Doe:** Hi.\n\n**[00:05] John Smith:** Hello.\n\n**[00:09] Jane Smith:** Morning."))
        #expect(files.summary == "Jane Doe opened. Jane Smith agreed.\n")
    }

    /// A voice left out when the voices are named later: its lines leave the transcript and its to-dos
    /// go with it, the other to-dos stay as they are (ticked or not), and the app is told the summary
    /// needs writing again, because what it says of that voice can't be cut out of it.
    @Test func voiceLeftOutLater() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("oatcake-save-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        let recordings = tmp.appendingPathComponent("recordings"), root = tmp.appendingPathComponent("Meetings")
        let id = "2026-11-10T17-00-00-000Z"
        let recDir = recordings.appendingPathComponent(id)
        try fm.createDirectory(at: recDir, withIntermediateDirectories: true)
        try #"{"title":"Suppliers","folder":"","startedAt":"2026-11-10T17:00:00.000Z"}"#.write(to: recDir.appendingPathComponent("call.json"), atomically: true, encoding: .utf8)
        let speaker = { (id: String) in SpeakerInfo(id: id, seconds: 60, embedding: nil, suggestion: nil, quotes: []) }
        let analysis = Analysis(title: "Suppliers", startedAt: "2026-11-10T17:00:00.000Z", endedAt: "2026-11-10T17:25:00.000Z",
                                lines: [Line(speaker: me, start: 1, end: 2, text: "Shall we start?"), Line(speaker: "A", start: 10, end: 12, text: "Two left."),
                                        Line(speaker: "B", start: 20, end: 22, text: "A table for four."), Line(speaker: "C", start: 30, end: 32, text: "Same here.")],
                                speakers: [speaker("A"), speaker("B"), speaker("C")],
                                echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: voiceprintModel)
        try encodeJSON(analysis).write(to: recDir.appendingPathComponent("analysis.json"), atomically: true, encoding: .utf8)
        var config = Config.defaults()
        config.myName = "John Doe"
        config.outputDir = root.path
        try FileManager.default.createDirectory(at: config.meetingsRoot, withIntermediateDirectories: true)
        let rec = try #require(Recordings.get(id, recordings: recordings))
        let saved = try saveMeeting(config, rec, decisions: suggestedDecisions(analysis), folder: "", unchecked: true, data: tmp)
        let meetings = Meetings(root: root)
        try meetings.write(saved, .summary, "- Voice 1 has two left. Voice 2 asked for a table.\n")
        try meetings.write(saved, .todo, "- [x] Ask for references — Voice 1\n- [ ] Book a table — Voice 2 — due Friday\n- [ ] Call the bank\n- [ ] Send the numbers — Voice 3\n")

        // Naming alone leaves nobody out; leaving out B does, and so does leaving out a voice B was merged into.
        let rec2 = try #require(Recordings.get(id, recordings: recordings))
        #expect(!leavesOutSavedVoice(rec2, ["A": .name("Jane Doe"), "B": .mixed, "C": .merge(into: "A")]))
        #expect(leavesOutSavedVoice(rec2, ["A": .ignore, "B": .merge(into: "A"), "C": .name("")]))
        let decisions: [String: Decision] = ["A": .name("Jane Doe"), "B": .ignore, "C": .name("Jane Smith")]
        #expect(leavesOutSavedVoice(rec2, decisions))
        _ = try saveMeeting(config, rec2, decisions: decisions, folder: "", into: saved, data: tmp)
        let files = try meetings.read(saved)
        #expect(!files.transcript.contains("A table for four.") && files.meta.participants == ["John Doe", "Jane Doe", "Jane Smith"])
        #expect(files.todo == "- [x] Ask for references — Jane Doe\n- [ ] Call the bank\n- [ ] Send the numbers — Jane Smith\n")
        // The summary has its names put in; the rest of it is the app's to have written again.
        #expect(files.summary == "- Jane Doe has two left. Voice 2 asked for a table.\n")
        // Checked now, so there's nothing on record to leave a voice out of.
        #expect(!leavesOutSavedVoice(try #require(Recordings.get(id, recordings: recordings)), decisions))
    }

    /// Naming a meeting's voices later writes its meeting.json again, and keeps the summary template
    /// it was regenerated with.
    @Test func templateSurvivesNamingLater() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("oatcake-save-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        let recordings = tmp.appendingPathComponent("recordings"), root = tmp.appendingPathComponent("Meetings")
        let id = "2026-11-10T18-00-00-000Z"
        let recDir = recordings.appendingPathComponent(id)
        try fm.createDirectory(at: recDir, withIntermediateDirectories: true)
        try #"{"title":"One-to-one","folder":"","startedAt":"2026-11-10T18:00:00.000Z"}"#.write(to: recDir.appendingPathComponent("call.json"), atomically: true, encoding: .utf8)
        let analysis = Analysis(title: "One-to-one", startedAt: "2026-11-10T18:00:00.000Z", endedAt: "2026-11-10T18:30:00.000Z",
                                lines: [Line(speaker: me, start: 1, end: 2, text: "How's it going?"), Line(speaker: "A", start: 5, end: 7, text: "Busy week.")],
                                speakers: [SpeakerInfo(id: "A", seconds: 60, embedding: nil, suggestion: nil, quotes: [])],
                                echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: voiceprintModel)
        try encodeJSON(analysis).write(to: recDir.appendingPathComponent("analysis.json"), atomically: true, encoding: .utf8)
        var config = Config.defaults()
        config.myName = "John Doe"
        config.outputDir = root.path
        try FileManager.default.createDirectory(at: config.meetingsRoot, withIntermediateDirectories: true)
        let rec = try #require(Recordings.get(id, recordings: recordings))
        let saved = try saveMeeting(config, rec, decisions: suggestedDecisions(analysis), folder: "", unchecked: true, data: tmp)
        let meetings = Meetings(root: root)
        try meetings.setSummaryTemplate(saved, "1:1 I lead")
        _ = try saveMeeting(config, try #require(Recordings.get(id, recordings: recordings)), decisions: ["A": .name("Jane Doe")],
                            folder: "", into: saved, data: tmp)
        let meta = try meetings.read(saved).meta
        #expect(meta.template == "1:1 I lead" && meta.participants == ["John Doe", "Jane Doe"] && meta.recording == id)
    }

    /// A meeting saved without checking that has since gone (to the Trash, say) takes its recording's
    /// clips and analysis with it at the next clear-up. A Meetings folder that isn't there at all (a
    /// drive that's unplugged) says nothing about one meeting, so nothing is cleared.
    @Test func uncheckedRecordingGoesWithItsMeeting() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("oatcake-save-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        let recordings = tmp.appendingPathComponent("recordings"), root = tmp.appendingPathComponent("Meetings")
        var config = Config.defaults()
        config.outputDir = root.path
        try FileManager.default.createDirectory(at: config.meetingsRoot, withIntermediateDirectories: true)
        func savedUnchecked(_ id: String) throws -> (dir: URL, meeting: String) {
            let recDir = recordings.appendingPathComponent(id)
            try fm.createDirectory(at: recDir.appendingPathComponent("clips"), withIntermediateDirectories: true)
            try #"{"title":"Sync","startedAt":"2026-11-10T15:00:00.000Z"}"#.write(to: recDir.appendingPathComponent("call.json"), atomically: true, encoding: .utf8)
            try Data([1]).write(to: recDir.appendingPathComponent("clips/A-1.wav"))
            let analysis = Analysis(title: "Sync", startedAt: "2026-11-10T15:00:00.000Z", endedAt: "2026-11-10T15:10:00.000Z",
                                    lines: [Line(speaker: "A", start: 1, end: 2, text: "Hi.")],
                                    speakers: [SpeakerInfo(id: "A", seconds: 40, embedding: nil, suggestion: nil, quotes: [])],
                                    echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: voiceprintModel)
            try encodeJSON(analysis).write(to: recDir.appendingPathComponent("analysis.json"), atomically: true, encoding: .utf8)
            let rec = try #require(Recordings.get(id, recordings: recordings))
            return (recDir, try saveMeeting(config, rec, decisions: suggestedDecisions(analysis), folder: "", unchecked: true, data: tmp))
        }
        let gone = try savedUnchecked("2026-11-10T15-00-00-000Z"), kept = try savedUnchecked("2026-11-10T15-00-01-000Z")
        #expect(gone.meeting != kept.meeting)

        // The Meetings folder can't be found: both stay.
        Recordings.tidySaved(meetingsRoot: tmp.appendingPathComponent("Unplugged"), recordings: recordings)
        #expect(fm.fileExists(atPath: gone.dir.path) && fm.fileExists(atPath: kept.dir.path))

        // One meeting is deleted: its recording goes, the other's clips stay to be named.
        try fm.removeItem(at: root.appendingPathComponent(gone.meeting))
        Recordings.tidySaved(meetingsRoot: root, recordings: recordings)
        #expect(!fm.fileExists(atPath: gone.dir.path))
        #expect(fm.fileExists(atPath: kept.dir.appendingPathComponent("clips/A-1.wav").path))
        #expect(Recordings.unchecked(recordings: recordings).map(\.id) == ["2026-11-10T15-00-01-000Z"])
    }

    /**
     * meeting.json as saving writes it, byte for byte: a call from a recurring calendar event that was
     * paused, with a summary template; the same meeting once it has been carried on; and a recording
     * imported from a file. The text expected is what saving wrote before it wrote MeetingMeta, so
     * the change to MeetingMeta changed nothing in the file, with the pauses it has kept since. Each also reads back as MeetingMeta and
     * is written again unchanged: MeetingMeta has every key saving writes. All made up.
     */
    @Test func meetingJSONAsSaved() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("oatcake-save-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        let recordings = tmp.appendingPathComponent("Recordings")
        var config = Config.defaults()
        config.myName = "John Doe"
        config.outputDir = tmp.appendingPathComponent("Meetings").path
        try FileManager.default.createDirectory(at: config.meetingsRoot, withIntermediateDirectories: true)
        config.keepAudio = false
        config.llm = LlmConfig(model: LlmConfig.ownServer)

        /// A recording as the recorder and the analysis leave one; `recorded`: paused at `pausedAt`, with
        /// a microphone track that long (a sparse file: its length is all that's read).
        func recording(_ id: String, _ call: CallInfo, endedAt: String, _ line: Line, pausedAt: Double? = nil, recorded: Double? = nil) throws -> Recording {
            let dir = recordings.appendingPathComponent(id)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try writeAtomic(dir.appendingPathComponent("call.json"), try encodeJSON(call))
            let analysis = Analysis(title: call.title, startedAt: call.startedAt, endedAt: endedAt, lines: [line],
                                    speakers: [SpeakerInfo(id: line.speaker, seconds: 300, embedding: nil, suggestion: nil, quotes: [])],
                                    echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: voiceprintModel)
            try writeAtomic(dir.appendingPathComponent("analysis.json"), try encodeJSON(analysis))
            if let pausedAt, let recorded {
                try writeAtomic(dir.appendingPathComponent(RecorderFile.meta),
                                try encodeJSON(RecorderMeta(startedAt: call.startedAt, endedAt: endedAt, micOffset: 0, systemOffset: 0, micPauses: [pausedAt])))
                let track = dir.appendingPathComponent(RecorderFile.micTrack)
                fm.createFile(atPath: track.path, contents: nil)
                let handle = try FileHandle(forWritingTo: track)
                try handle.truncate(atOffset: UInt64(recorded * Double(sampleRate) * 2))
                try handle.close()
            }
            return try #require(Recordings.get(id, recordings: recordings))
        }
        func save(_ rec: Recording, _ name: String) throws -> String {
            try saveMeeting(config, rec, decisions: ["A": .name(name)], folder: "Team", title: rec.title, voiceprints: tmp.appendingPathComponent("voiceprints.json"),
                            todoReminders: tmp.appendingPathComponent("todo-reminders.json"), afterSave: tmp.appendingPathComponent("after-save.json"))
        }
        func written(_ rel: String) throws -> String {
            let file = config.meetingsRoot.appendingPathComponent(rel).appendingPathComponent("meeting.json")
            let text = readText(file)
            #expect(try encodeJSON(readJSON(MeetingMeta.self, file)) + "\n" == text)
            return text
        }

        let first = try recording("2026-11-10T14-00-00-000Z",
                                  CallInfo(title: "Weekly sync", folder: "Team", startedAt: "2026-11-10T14:00:00.000Z", eventId: "made-up-event",
                                           series: "made-up-series@example.com", calendarIDs: [UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!],
                                           summaryTemplate: "Stand-up"),
                                  endedAt: "2026-11-10T14:35:00.000Z", Line(speaker: "A", start: 600, end: 604, text: "The deck is late."),
                                  pausedAt: 900, recorded: 1_987.25)
        let rel = try save(first, "Jane Smith")
        #expect(try written(rel) == """
            {
              "calendarIDs" : [
                "6F9619FF-8B86-D011-B42D-00C04FC964FF"
              ],
              "endedAt" : "2026-11-10T14:35:00.000Z",
              "length" : 1987.25,
              "participants" : [
                "John Doe",
                "Jane Smith"
              ],
              "pauses" : [
                900
              ],
              "recording" : "2026-11-10T14-00-00-000Z",
              "series" : "made-up-series@example.com",
              "startedAt" : "2026-11-10T14:00:00.000Z",
              "template" : "Stand-up",
              "title" : "Weekly sync"
            }

            """)

        let second = try recording("2026-11-10T15-10-00-000Z",
                                   CallInfo(title: "Weekly sync", folder: "Team", startedAt: "2026-11-10T15:10:00.000Z",
                                            carriesOn: CarryOn(meeting: rel, recording: first.id)),
                                   endedAt: "2026-11-10T15:20:00.000Z", Line(speaker: "A", start: 1, end: 3, text: "Where were we?"))
        #expect(try written(try save(second, "Joe Bloggs")) == """
            {
              "calendarIDs" : [
                "6F9619FF-8B86-D011-B42D-00C04FC964FF"
              ],
              "carriedOn" : [
                {
                  "at" : 1988,
                  "recording" : "2026-11-10T15-10-00-000Z",
                  "startedAt" : "2026-11-10T15:10:00.000Z"
                }
              ],
              "endedAt" : "2026-11-10T15:20:00.000Z",
              "length" : 2588,
              "participants" : [
                "John Doe",
                "Jane Smith",
                "Joe Bloggs"
              ],
              "pauses" : [
                900
              ],
              "recording" : "2026-11-10T14-00-00-000Z",
              "series" : "made-up-series@example.com",
              "startedAt" : "2026-11-10T14:00:00.000Z",
              "template" : "Stand-up",
              "title" : "Weekly sync"
            }

            """)

        let file = try recording("2026-11-12T09-30-00-000Z", CallInfo(title: "Voice memo", folder: "", startedAt: "2026-11-12T09:30:00.000Z", imported: true),
                                 endedAt: "2026-11-12T09:31:00.000Z", Line(speaker: "A", start: 2, end: 4, text: "A note to self."))
        #expect(try written(try save(file, "Jane Smith")) == """
            {
              "endedAt" : "2026-11-12T09:31:00.000Z",
              "imported" : true,
              "participants" : [
                "Jane Smith"
              ],
              "recording" : "2026-11-12T09-30-00-000Z",
              "startedAt" : "2026-11-12T09:30:00.000Z",
              "title" : "Voice memo"
            }

            """)
    }

    /// New names go in as whole words, and names that swap places don't run into each other.
    @Test func renamingPeople() {
        #expect(renamePeople("Voice 1 and Voice 12 met Voice 1.", ["Voice 1": "Jane Roe"]) == "Jane Roe and Voice 12 met Jane Roe.")
        #expect(renamePeople("John told Johnny.", ["John": "Johnny", "Johnny": "John"]) == "Johnny told John.")
        #expect(renamePeople("Several people agreed.", ["Several people": "Jane Roe"]) == "Several people agreed.")
        #expect(renamePeople("(Voice 2) owns it", ["Voice 2": "Jane Roe (PM)"]) == "(Jane Roe (PM)) owns it")
    }
}
