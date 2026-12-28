import AVFoundation
import Foundation
@testable import OatcakeCore
import Testing

@Suite struct MeetingsTests {
    /// The app and the MCP server are two processes, so the in-process lock doesn't keep their changes
    /// apart: the lock on the Meetings folder does. Here one writer holds it through its own handle,
    /// as the other process would, between reading todo.md and writing it back, and the app's addition
    /// waits for it rather than being written over.
    @Test func writersInTwoProcessesDontLoseAnAddition() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-lock-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("todo.md")
        try "- [ ] Renew the domain\n".write(to: file, atomically: true, encoding: .utf8)
        let meetings = Meetings(root: root)
        try await whileAnotherProcessChanges(file, in: root, { addTodo($0, "From the other process") }) {
            try meetings.addTodo("", "From the app")
        }
        #expect(readText(file) == "- [ ] Renew the domain\n- [ ] From the other process\n- [ ] From the app\n")
        // A folder that can't be locked (here, one that isn't there) leaves the change to go ahead.
        #expect(holdingFolderLock(root.appendingPathComponent("Not there")) { 42 } == 42)
    }

    /// A new title or summary template waits for a change to meeting.json that's under way (a tag
    /// added, here by another process), then makes its own to the file as that left it: neither is
    /// written over. The folder takes the new title once its meeting.json has it.
    @Test func meetingJSONIsChangedOnceAtATime() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "Team/2026-11-10 1400 Weekly sync"
        try meetings.write(rel, .summary, "## Launch\n", meta: #"{"recording":"2026-11-10T14-00-00-000Z","title":"Weekly sync"}"#)
        let library = Meetings(root: meetings.root)
        let file = meetings.root.appendingPathComponent(rel + "/meeting.json")
        try await whileAnotherProcessChanges(file, in: meetings.root, changingJSON { $0["tags"] = ["launch"] }) {
            try library.setSummaryTemplate(rel, "Stand-up")
        }
        try await whileAnotherProcessChanges(file, in: meetings.root, changingJSON { $0["participants"] = ["John Doe", "Jane Smith"] }) {
            _ = try library.retitle(rel, to: "Launch plan")
        }
        let meta = try library.read("Team/2026-11-10 1400 Launch plan").meta
        #expect(meta.title == "Launch plan" && meta.template == "Stand-up" && meta.tags == ["launch"])
        #expect(meta.participants == ["John Doe", "Jane Smith"] && meta.recording == "2026-11-10T14-00-00-000Z")
    }

    @Test func savedRecordingAudio() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-playback-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let root = tmp.appendingPathComponent("Meetings")
        let rel = "Team/Weekly sync"
        let dir = root.appendingPathComponent(rel)
        let audio = dir.appendingPathComponent("audio.m4a")
        let outside = tmp.appendingPathComponent("audio.m4a")
        let meetings = Meetings(root: root)
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data().write(to: outside)

        #expect(meetings.recordingAudio(rel) == nil)
        try fm.createDirectory(at: audio, withIntermediateDirectories: false)
        #expect(meetings.recordingAudio(rel) == nil)
        try fm.removeItem(at: audio)
        try fm.createSymbolicLink(at: audio, withDestinationURL: outside)
        try fm.createSymbolicLink(at: root.appendingPathComponent("Outside"), withDestinationURL: tmp)
        #expect(meetings.recordingAudio(rel) == nil)
        #expect(meetings.recordingAudio("Outside") == nil)
        #expect(meetings.recordingAudio("..") == nil)
        try fm.removeItem(at: audio)
        try Data().write(to: audio)
        #expect(meetings.recordingAudio(rel)?.path == audio.resolvingSymlinksInPath().path)
    }

    /// A folder in the Meetings folder that's a link to somewhere outside it isn't listed, read or
    /// written through, though what it leads to looks like a meeting. A link to a meeting inside the
    /// folder works as that meeting.
    @Test func linksOutOfTheFolderAreRefused() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("oatcake-linked-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        let root = tmp.appendingPathComponent("Meetings")
        let outside = tmp.appendingPathComponent("Elsewhere/2026-11-05 1400 Weekly sync")
        let inside = root.appendingPathComponent("Team/2026-11-06 1000 Planning")
        for dir in [outside, inside] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try #"{"title":"Weekly sync"}"#.write(to: dir.appendingPathComponent("meeting.json"), atomically: true, encoding: .utf8)
            try "First line of prose.\n".write(to: dir.appendingPathComponent("summary.md"), atomically: true, encoding: .utf8)
        }
        try fm.createSymbolicLink(atPath: root.appendingPathComponent("Linked meeting").path, withDestinationPath: "../Elsewhere/2026-11-05 1400 Weekly sync")
        try fm.createSymbolicLink(atPath: root.appendingPathComponent("Linked folder").path, withDestinationPath: outside.deletingLastPathComponent().path)
        try fm.createSymbolicLink(atPath: root.appendingPathComponent("Planning").path, withDestinationPath: "Team/2026-11-06 1000 Planning")
        let meetings = Meetings(root: root)

        let tree = meetings.tree()
        #expect(tree.find("Linked meeting") == nil && tree.find("Linked folder") == nil)
        #expect(Set(tree.allMeetings.map(\.path)) == ["Planning", "Team/2026-11-06 1000 Planning"])
        for rel in ["Linked meeting", "Linked folder/2026-11-05 1400 Weekly sync"] {
            #expect(throws: OatcakeError.self) { try meetings.read(rel) }
            #expect(throws: OatcakeError.self) { try meetings.write(rel, .summary, "Written through the link.") }
            #expect(throws: OatcakeError.self) { try meetings.addTodo(rel, "Send the deck") }
        }
        #expect(throws: OatcakeError.self) { try meetings.createFolder(in: "Linked folder", named: "New") }
        #expect(meetings.search("prose", in: [("Linked meeting", "Weekly sync")]).isEmpty)
        #expect(readText(outside.appendingPathComponent("summary.md")) == "First line of prose.\n")
        #expect(try fm.contentsOfDirectory(atPath: outside.path).sorted() == ["meeting.json", "summary.md"])
        #expect(try fm.contentsOfDirectory(atPath: outside.deletingLastPathComponent().path) == ["2026-11-05 1400 Weekly sync"])

        // The link inside the folder is read and written as the meeting it leads to.
        #expect(tree.find("Planning")?.preview == "First line of prose.")
        #expect(try meetings.read("Planning").summary == "First line of prose.\n")
        try meetings.write("Planning", .notes, "Bring the figures.")
        #expect(readText(inside.appendingPathComponent("notes.md")) == "Bring the figures.")
    }

    /// A meeting's own file that's a link to somewhere outside the Meetings folder is as good as not
    /// there: it isn't read, previewed, searched or listed as a to-do, and what's saved replaces the
    /// link rather than going through it. One that leads to another file inside the folder works. A
    /// meeting.json that's a link out leaves a plain folder.
    @Test func fileLinksOutOfTheFolderAreRefused() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("oatcake-linked-files-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        let root = tmp.appendingPathComponent("Meetings"), elsewhere = tmp.appendingPathComponent("Elsewhere")
        let rel = "Team/2026-11-07 0900 Review", details = "Team/2026-11-08 1000 Linked details"
        let review = root.appendingPathComponent(rel), planning = root.appendingPathComponent("Team/2026-11-06 1000 Planning")
        for dir in [elsewhere, review, planning, root.appendingPathComponent(details)] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let kept = [("summary.md", "Kept elsewhere.\n"), ("notes.md", "Private notes.\n"), ("todo.md", "- [ ] Pay the invoice\n"),
                    ("meeting.json", #"{"title":"Elsewhere"}"#)]
        for (name, text) in kept { try text.write(to: elsewhere.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        try #"{"title":"Planning"}"#.write(to: planning.appendingPathComponent("meeting.json"), atomically: true, encoding: .utf8)
        try "Jane Doe: the figures are in.\n".write(to: planning.appendingPathComponent("transcript.md"), atomically: true, encoding: .utf8)
        try #"{"title":"Review"}"#.write(to: review.appendingPathComponent("meeting.json"), atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(atPath: review.appendingPathComponent("summary.md").path, withDestinationPath: "../../../Elsewhere/summary.md")
        for name in ["notes.md", "todo.md"] {
            try fm.createSymbolicLink(atPath: review.appendingPathComponent(name).path, withDestinationPath: elsewhere.appendingPathComponent(name).path)
        }
        try fm.createSymbolicLink(atPath: review.appendingPathComponent("transcript.md").path, withDestinationPath: "../2026-11-06 1000 Planning/transcript.md")
        try fm.createSymbolicLink(atPath: root.appendingPathComponent(details).appendingPathComponent("meeting.json").path,
                                  withDestinationPath: elsewhere.appendingPathComponent("meeting.json").path)
        let meetings = Meetings(root: root)

        let tree = meetings.tree()
        #expect(tree.find(rel)?.kind == .meeting && tree.find(rel)?.preview == "")
        #expect(tree.find(details)?.kind == .folder)
        let files = try meetings.read(rel)
        #expect(files.summary == "" && files.notes == "" && files.todo == "" && files.meta.title == "Review")
        #expect(files.transcript == "Jane Doe: the figures are in.\n")
        let all = tree.allMeetings.map { (path: $0.path, label: $0.title ?? $0.name) }
        #expect(meetings.search("elsewhere", in: all).isEmpty && meetings.search("invoice", in: all).isEmpty)
        #expect(meetings.search("figures", in: all).map(\.path).contains(rel))
        #expect(!meetings.allTodos().contains { $0.path == rel })
        #expect(try meetings.readTodo(rel) == "")
        #expect(try meetings.toggleTodo(rel, parseTodos("- [ ] Pay the invoice")[0]) == false)
        #expect(throws: OatcakeError.self) { try meetings.retitle(details, to: "Renamed") }

        try meetings.addTodo(rel, "Send the deck")
        #expect(try meetings.readTodo(rel).contains("Send the deck"))
        for (name, text) in kept { #expect(readText(elsewhere.appendingPathComponent(name)) == text) }
    }

    @Test func folderNames() {
        var c = DateComponents()
        (c.year, c.month, c.day, c.hour, c.minute) = (2026, 11, 5, 14, 0)
        let date = gregorian.date(from: c)!
        #expect(meetingFolderName(title: "John / Jane: 1:1", startedAt: date) == "2026-11-05 1400 John - Jane- 1-1")
        #expect(meetingFolderName(title: "  ", startedAt: date) == "2026-11-05 1400 Call")
        #expect(loose("John & Jane 1:1") == loose("John & Jane 1-1"))
        #expect(safeName("A/B:  C") == "A-B- C")
        #expect(safeName(" ..Hidden") == "Hidden" && seriesFolder("...") == "Untitled")
    }

    /**
     * One rule makes every folder name Oatcake makes from a title: a meeting's (its date, then the
     * title), a recurring call's and an imported series'. There were two, which disagreed
     * on a "\", a run of spaces and dots at the start, and each kind of folder keeps the names it had:
     * a call's or a series' folder is looked for by its name (an import puts the next meeting of the
     * series in it), so those names are exactly as before. A meeting's folder is found by its
     * recording, so only a new meeting's name changes, and only for a title with a "\" or a run of
     * spaces (saveMeeting still finds one saved under the name before: earlierNamesStillFound).
     * The names before the change are written out here, as they came from the two rules then.
     */
    @Test func oneRuleForFolderNames() {
        var c = DateComponents()
        (c.year, c.month, c.day, c.hour, c.minute) = (2026, 11, 5, 14, 0)
        let date = gregorian.date(from: c)!
        // A title, its series folder's name (a call's new folder has the same, but "Calls" for
        // nothing), and its meeting folder's name after the date then and now.
        let names: [(title: String, series: String, meetingThen: String, meetingNow: String)] = [
            ("Weekly sync", "Weekly sync", "Weekly sync", "Weekly sync"),
            ("John / Jane: 1:1", "John - Jane- 1-1", "John - Jane- 1-1", "John - Jane- 1-1"),
            ("Trailing dots...", "Trailing dots...", "Trailing dots...", "Trailing dots..."),
            ("  Leading and trailing spaces  ", "Leading and trailing spaces", "Leading and trailing spaces", "Leading and trailing spaces"),
            ("Sync . ", "Sync .", "Sync .", "Sync ."),
            ("Café planning", "Café planning", "Café planning", "Café planning"),
            ("Cafe\u{301} planning", "Cafe\u{301} planning", "Cafe\u{301} planning", "Cafe\u{301} planning"),
            ("Lǜsè, lǚxíng", "Lǜsè, lǚxíng", "Lǜsè, lǚxíng", "Lǜsè, lǚxíng"),
            ("🎉 Launch 🎉", "🎉 Launch 🎉", "🎉 Launch 🎉", "🎉 Launch 🎉"),
            ("/", "-", "-", "-"),
            // Where the two rules disagreed. Dots at the start only hide a series' folder: a
            // meeting's starts with its date, so keeps them.
            (".NET sync", "NET sync", ".NET sync", ".NET sync"),
            ("...", "Untitled", "...", "..."),
            (" .Weekly:  sync ", "Weekly- sync", ".Weekly-  sync", ".Weekly- sync"),
            (#"Q4 \ Q1 review"#, #"Q4 \ Q1 review"#, "Q4 - Q1 review", #"Q4 \ Q1 review"#),
            (#"a/b\c:d"#, #"a-b\c-d"#, "a-b-c-d", #"a-b\c-d"#),
            (#"\"#, #"\"#, "-", #"\"#),
            ("Weekly  sync", "Weekly sync", "Weekly  sync", "Weekly sync"),
            ("Weekly\tsync", "Weekly sync", "Weekly\tsync", "Weekly sync"),
            ("Line\nbreak", "Line break", "Line\nbreak", "Line break"),
            ("Non-breaking\u{A0}\u{A0}space", "Non-breaking space", "Non-breaking\u{A0}\u{A0}space", "Non-breaking space"),
            ("🎉  🎉", "🎉 🎉", "🎉  🎉", "🎉 🎉"),
            ("   ", "Untitled", "Call", "Call"),
        ]
        for name in names {
            #expect(seriesFolder(name.title) == name.series, "\(name.title)")
            #expect(newFolderName(forCall: name.title) == (name.series == "Untitled" ? "Calls" : name.series), "\(name.title)")
            #expect(meetingFolderName(title: name.title, startedAt: date) == "2026-11-05 1400 " + name.meetingNow, "\(name.title)")
            #expect(earlierMeetingFolderName(title: name.title, startedAt: date) == "2026-11-05 1400 " + name.meetingThen, "\(name.title)")
        }
        // A long title is cut as it was: the date is part of the meeting folder's name, so its title is cut sooner.
        let long = String(repeating: "Ünïcödé planning with Jane Doe 👍🏽 ", count: 12).trimmed
        #expect(seriesFolder(long) == String(repeating: "Ünïcödé planning with Jane Doe 👍🏽 ", count: 5) + "Ünïcödé planning with Jane Doe")
        #expect(meetingFolderName(title: long, startedAt: date) == earlierMeetingFolderName(title: long, startedAt: date))
        #expect(meetingFolderName(title: long, startedAt: date).hasSuffix("👍🏽 Ünïcödé plannin"))
    }

    /// A long title is cut to fit a folder's name wherever a folder is named after one: a meeting
    /// renamed, a meeting imported and the folder its series goes in, and a recurring call's own
    /// folder. It's cut at a whole character, to 255 bytes of UTF-8 and to 255 UTF-16 units with its
    /// accents taken apart, which is what the Mac's own disk counts ("ǜ" is two bytes but three
    /// units). meeting.json keeps the whole title.
    @Test func longTitlesAreCutToFitAFolderName() throws {
        // Fits, and isn't cut much shorter than it need be. A name read back from the disk has its
        // accents taken apart, so its bytes are counted as the title's were, with them put together.
        func fits(_ name: String) -> Bool {
            let sizes = [name.precomposedStringWithCanonicalMapping.utf8.count, name.decomposedStringWithCanonicalMapping.utf16.count]
            return sizes.max()! <= 255 && sizes.max()! > 245
        }
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let library = Meetings(root: meetings.root)
        for (rel, title) in [("2026-11-10 1400 Weekly sync", String(repeating: "Ünïcödé planning with Jane Doe 👍🏽 ", count: 12).trimmed),
                             ("2026-11-11 0900 Pinyin class", String(repeating: "Lǜsè, lǚxíng with John Doe ", count: 12).trimmed)] {
            try meetings.write(rel, .summary, "## Launch\n", meta: #"{"title":"Weekly sync"}"#)
            let renamed = try library.retitle(rel, to: title)
            let name = (renamed as NSString).lastPathComponent
            #expect(fits(name) && name.hasPrefix(String(rel.prefix(16))) && title.hasPrefix(withoutFolderDate(name)))
            #expect(try library.read(renamed).meta.title == title)
        }

        // Imported twice in the same minute, so into a folder for its series, the second numbered.
        let long = String(repeating: "Ünïcödé review with Jane Smith 👍🏽 ", count: 12).trimmed
        let series = "Granola/" + seriesFolder(long)
        let started = try #require(parseISO("2026-11-10T14:00:00.000Z"))
        for _ in 0..<2 { try writeImported(meetings.root, base: series, title: long, startedAt: started, files: ["meeting.json": "{}\n"]) }
        let imported = try FileManager.default.contentsOfDirectory(atPath: meetings.root.appendingPathComponent(series).path)
        #expect(imported.count == 2 && imported.allSatisfy(fits) && imported.contains { $0.hasSuffix(" (2)") })
        #expect(fits(seriesFolder(long)) && long.hasPrefix(seriesFolder(long)))
        // A recurring call's folder, named after the call.
        let call = String(repeating: "Ünïcödé standup with John Doe ", count: 12).trimmed
        #expect(try library.folderForEvent(title: call, recurring: true) == newFolderName(forCall: call) && fits(newFolderName(forCall: call)))
    }

    /// A Meetings folder that isn't there (moved or renamed in Finder, or on a drive that isn't plugged
    /// in) isn't made again: not by reading it, nor by a call's folder being worked out, nor by a
    /// folder being made in it, which says why it can't be. Once it's back, it's as before.
    @Test func aMissingMeetingsFolderIsNotMadeAgain() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-missing-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let root = tmp.appendingPathComponent("Meetings")
        let meetings = Meetings(root: root)
        #expect(meetings.isMissing && meetings.tree().allMeetings.isEmpty)
        // A recurring call's own folder is made with the meeting, once it can be saved.
        #expect(try meetings.folderForEvent(title: "Weekly sync", recurring: true) == "Weekly sync")
        let said = "Your Meetings folder isn’t there (\((root.path as NSString).abbreviatingWithTildeInPath)). It may have been moved or renamed, or be on a drive that isn’t plugged in: put it back, or choose it again in Settings › Storage."
        #expect(throws: OatcakeError(said)) { try meetings.createFolder(in: "", named: "Team") }
        #expect(!FileManager.default.fileExists(atPath: root.path))

        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        #expect(!meetings.isMissing)
        #expect(try meetings.createFolder(in: "", named: "Team") == "Team")
        #expect(try meetings.folderForEvent(title: "Weekly sync", recurring: true) == "Weekly sync" && meetings.tree().find("Weekly sync") != nil)
    }

    /// A meeting's file that's there and can't be read (its permissions here; a disk error, or an
    /// iCloud file that can't be downloaded) isn't taken for an empty one: adding a to-do or a note,
    /// and an edit typed over what read as blank, each fail saying so, and the file is left byte for
    /// byte as it was. Reading it to show it gives blank, and that isn't kept once it can be read.
    @Test func aFileThatCannotBeReadIsNotWrittenOver() throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "2026-11-10 1400 Weekly sync"
        try meetings.write(rel, .todo, "- [ ] Send the deck — Jane Doe\n", meta: #"{"title":"Weekly sync"}"#)
        try meetings.write(rel, .notes, "[00:01] Pricing agreed\n")
        try meetings.write(rel, .summary, "The renewal is agreed.\n")
        let library = Meetings(root: meetings.root)
        let dir = meetings.root.appendingPathComponent(rel)
        let files = ["todo.md", "notes.md", "summary.md", "meeting.json"].map { dir.appendingPathComponent($0) }
        let before = try files.map { try Data(contentsOf: $0) }
        func permissions(_ mode: Int) throws { for file in files { try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path) } }
        try permissions(0o000)
        defer { try? permissions(0o644) }

        let error = #expect(throws: OatcakeError.self) { try library.addTodo(rel, "Book the room") }
        #expect(error?.message.hasPrefix("Couldn’t read todo.md, so Oatcake stopped rather than write without it.") == true)
        #expect(throws: OatcakeError.self) { try library.addNote(rel, "Ask about the rota") }
        // The window read it as blank, and that's what was typed over.
        #expect(throws: OatcakeError.self) { try library.write(rel, .notes, "Typed over", ifUnchangedFrom: "") }
        var edits = MeetingEdits()
        edits.typed("Typed over", in: rel, .summary, before: "")
        let outcome = edits.save(to: library)
        #expect(outcome.count == 1 && edits.isWaiting(in: rel))
        if case .failed(_, let said)? = outcome.first { #expect(said.hasPrefix("Couldn’t read summary.md")) } else { Issue.record("The edit wasn't said to have failed") }
        // Shown as blank meanwhile: no preview, no title, nothing found in it.
        let all = { (tree: TreeNode) in tree.allMeetings.map { (path: $0.path, label: $0.title ?? $0.name) } }
        let blank = library.tree()
        #expect(blank.find(rel)?.preview == "" && blank.find(rel)?.title == nil && library.search("renewal", in: all(blank)).isEmpty)
        // Regenerate compares what was there when the model was asked with what's there now: two blank
        // reads of a file that can't be read aren't "unchanged".
        let config = with(Config.defaults()) { $0.outputDir = meetings.root.path }
        #expect(throws: OatcakeError.self) { try writeRegenerated(.summary, SummaryDraft(summary: "A new summary.\n", todo: ""), config: config, meeting: rel, previous: "") }
        #expect(throws: OatcakeError.self) { try writeRegenerated(.todos, SummaryDraft(summary: "", todo: "- [ ] Another\n"), config: config, meeting: rel, previous: "") }

        try permissions(0o644)
        #expect(try files.map { try Data(contentsOf: $0) } == before)
        // Readable again, its modified times as they were: read afresh, not as the blank read was kept.
        let back = library.tree()
        #expect(back.find(rel)?.preview == "The renewal is agreed." && back.find(rel)?.title == "Weekly sync")
        #expect(library.search("renewal", in: all(back)).map(\.path) == [rel])

        // Only the to-dos can't be read: the summary isn't written either, or trying again would put
        // it in twice.
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: files[0].path)
        let draft = SummaryDraft(summary: "A new summary.\n", todo: "- [ ] Another\n")
        #expect(throws: OatcakeError.self) { try writeSummary(draft, config: config, meeting: rel) }
        try permissions(0o644)
        #expect(try files.map { try Data(contentsOf: $0) } == before)
    }

    /// An event whose title starts with a dot doesn't get a folder nobody can see.
    @Test func noHiddenFolders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-hidden-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let meetings = Meetings(root: root)
        let folder = try meetings.folderForEvent(title: ".Standup", recurring: true)
        #expect(folder == "Standup" && meetings.tree().find(folder) != nil)
        #expect(throws: OatcakeError("Names can't start with a dot")) { try meetings.createFolder(in: "", named: ".hidden") }
        #expect(throws: OatcakeError("Names can't start with a dot")) { try meetings.rename(folder, to: "..") }
    }

    /// Ticking and adding to-dos works on the file as it is now, not as it was when the screen read it.
    @Test func todosFromTheFileAsItIs() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-todos-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let rel = "Team/2026-11-09 1000 Weekly sync"
        let file = root.appendingPathComponent(rel + "/todo.md")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let meetings = Meetings(root: root)
        // The screen read "One" and "Two"; the summary's to-do has been put above them since.
        try "- [ ] From the summary\n- [ ] One\n- [ ] Two\n".write(to: file, atomically: true, encoding: .utf8)
        let shown = parseTodos("- [ ] One\n- [ ] Two\n")
        try meetings.toggleTodo(rel, shown[1])
        #expect(readText(file) == "- [ ] From the summary\n- [ ] One\n- [x] Two\n")
        try meetings.toggleTodo(rel, shown[0])
        try meetings.toggleTodo(rel, with(shown[0]) { $0.text = "No longer there" })
        try meetings.addTodo(rel, "Three — John")
        #expect(readText(file) == "- [ ] From the summary\n- [x] One\n- [x] Two\n- [ ] Three — John\n")
        // The Meetings folder's own list.
        try meetings.addTodo("", "Of my own")
        try meetings.toggleTodo("", parseTodos("- [ ] Of my own")[0])
        #expect(readText(root.appendingPathComponent("todo.md")) == "- [x] Of my own\n")
        // Your own list's to-dos can be put right, keeping their tick, or deleted; only todo.md is read for them.
        try meetings.addTodo("", "Renew the domian — John")
        var mine = parseTodos(try meetings.readTodo(""))
        #expect(try meetings.editTodo("", mine[1], to: typedTodo("Renew the domain - John - due Fri")))
        #expect(try meetings.editTodo("", mine[0], to: "Of my own, done — John"))
        #expect(try meetings.readTodo("") == "- [x] Of my own, done — John\n- [ ] Renew the domain — John — due Fri\n")
        mine = parseTodos(try meetings.readTodo(""))
        #expect(try meetings.editTodo("", mine[0], to: nil))
        #expect(try !meetings.editTodo("", with(mine[0]) { $0.text = "Gone since" }, to: nil))
        #expect(try meetings.readTodo("") == "- [ ] Renew the domain — John — due Fri\n" && meetings.readTodo("Team").isEmpty)
        // A file with a byte that isn't text (another editor's doing) still reads, so it isn't taken for empty and saved over.
        try Data([0x2D, 0x20, 0x5B, 0x20, 0x5D, 0x20, 0xFF, 0x4F, 0x6E, 0x65, 0x0A]).write(to: file)
        #expect(parseTodos(readText(file)).count == 1 && readText(file).contains("One"))
    }

    /// The To-dos page's lists are read from a tree that has just been read, without walking the folder again.
    @Test func todosFromATreeAlreadyRead() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-alltodos-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        func meeting(_ rel: String, todo: String?) throws {
            let dir = root.appendingPathComponent(rel)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try "{}".write(to: dir.appendingPathComponent("meeting.json"), atomically: true, encoding: .utf8)
            try todo?.write(to: dir.appendingPathComponent("todo.md"), atomically: true, encoding: .utf8)
        }
        try meeting("Team/2026-11-09 1000 Weekly sync", todo: "- [ ] One\n")
        try meeting("2026-11-10 0900 One-off", todo: nil)
        try "- [ ] Mine\n".write(to: root.appendingPathComponent("todo.md"), atomically: true, encoding: .utf8)
        let meetings = Meetings(root: root)
        let tree = meetings.tree()
        // A meeting that arrives after the tree was read isn't in it, and isn't looked for.
        try meeting("2026-11-11 0900 Later", todo: "- [ ] Two\n")
        let fromTree = meetings.allTodos(in: tree)
        // Your own list first, then the meetings that have one.
        #expect(fromTree.map(\.path) == ["", "Team/2026-11-09 1000 Weekly sync"] && fromTree.map(\.todo) == ["- [ ] Mine\n", "- [ ] One\n"])
        #expect(Set(meetings.allTodos().map(\.path)) == ["", "Team/2026-11-09 1000 Weekly sync", "2026-11-11 0900 Later"])
    }

    /// A meeting with no title in meeting.json, or a blank one, goes by its folder's name without the
    /// date it starts with, wherever it's shown: the meeting list, the To-dos page, and what Ask, a
    /// summary and Reminders are given. Ask has the date from `startedAt`, after the title.
    @Test func anUntitledMeetingGoesByItsFolderName() throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        try meetings.write("Team/2026-11-05 1400 Planning", .todo, "- [ ] Book the room — Jane Doe\n")
        try meetings.write("2026-11-06 0900 Retro", .todo, "- [ ] Send the notes — John Smith\n",
                           meta: #"{"title":" ","startedAt":"\#(localISO("2026-11-06 09:00"))"}"#)
        try meetings.write("2026-11-07 1000 Launch", .todo, "- [ ] Ship it\n", meta: #"{"title":"Launch plan"}"#)
        let library = Meetings(root: meetings.root)
        let tree = library.tree()
        #expect(tree.allMeetings.map(meetingTitle).sorted() == ["Launch plan", "Planning", "Retro"])
        #expect(library.allTodos(in: tree).map(\.title).sorted() == ["Launch plan", "Planning", "Retro"])
        let retro = try library.read("2026-11-06 0900 Retro").meta
        #expect(titleOfMeeting("2026-11-06 0900 Retro", retro) == "Retro")
        #expect(heading(2, "2026-11-06 0900 Retro", retro) == "[M2] Retro · Fri, Nov 6, 2026")
    }

    /// Each meeting's to-dos are kept between reads of the tree, and read again once their file changes,
    /// goes, or can be read again after it couldn't.
    @Test func todosAreReadAgainWhenTheirFileChanges() throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        let rel = "Team/2026-11-09 1000 Weekly sync"
        try folder.write(rel, .todo, "- [ ] One\n")
        let file = folder.root.appendingPathComponent(rel + "/todo.md")
        let meetings = Meetings(root: folder.root)
        let todos = { meetings.allTodos(in: meetings.tree()).first { $0.path == rel }?.todo }
        #expect(todos() == "- [ ] One\n")
        // Changed by another program, in place.
        try Data("- [x] One\n- [ ] Two\n".utf8).write(to: file)
        #expect(todos() == "- [x] One\n- [ ] Two\n")
        // Can't be read: blank, as before, and not kept as blank. Readable again, with the same time,
        // size and inode, it's read afresh.
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        #expect(todos() == "")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        #expect(todos() == "- [x] One\n- [ ] Two\n")
        try FileManager.default.removeItem(at: file)
        #expect(todos() == nil)
    }

    @Test func fileOperations() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let meetings = Meetings(root: root)
        let team = try meetings.createFolder(in: "", named: "Team 51")
        let leads = try meetings.createFolder(in: team, named: "Leads sync")
        let m = root.appendingPathComponent("\(leads)/2026-10-29 1630 Leads sync")
        try FileManager.default.createDirectory(at: m, withIntermediateDirectories: true)
        try #"{"title":"Leads sync","startedAt":"2026-10-29T16:30:00.000Z"}"#.write(to: m.appendingPathComponent("meeting.json"), atomically: true, encoding: .utf8)
        try "# Old\n- **Date:** x\n\nFirst line of prose.\n".write(to: m.appendingPathComponent("summary.md"), atomically: true, encoding: .utf8)
        try "- [ ] Do it — Jane\n".write(to: m.appendingPathComponent("todo.md"), atomically: true, encoding: .utf8)

        let tree = meetings.tree()
        #expect(tree.allMeetings.count == 1)
        #expect(tree.find("Team 51/Leads sync")?.meetings.first?.preview == "First line of prose.")
        #expect(matchingFolder("Team 51 – Leads sync", in: tree) == "Team 51/Leads sync")
        #expect(matchingFolder("leads SYNC!", in: tree) == "Team 51/Leads sync")
        #expect(throws: OatcakeError.self) { try resolveInside(root, "../escape") }
        #expect(throws: OatcakeError.self) { try meetings.createFolder(in: "", named: "a/b") }

        let moved = try meetings.move("Team 51/Leads sync", into: "")
        #expect(moved == "Leads sync")
        #expect(throws: OatcakeError.self) { try meetings.move("Team 51", into: "Team 51") }
        #expect(try meetings.rename("Team 51", to: "team 51") == "team 51")
        #expect(meetings.allTodos().map(\.path) == ["Leads sync/2026-10-29 1630 Leads sync"])
        #expect(try meetings.folderForEvent(title: "Leads sync", recurring: true) == "Leads sync")
        #expect(try meetings.folderForEvent(title: "Weekly: new", recurring: true) == "Weekly- new")
        #expect(try meetings.folderForEvent(title: "One-off", recurring: false) == "")

        // Renaming a meeting changes its title and its folder's name, and keeps meeting.json's other keys.
        let meeting = "Leads sync/2026-10-29 1630 Leads sync"
        try #"{"title":"Leads sync","startedAt":"2026-10-29T16:30:00.000Z","recording":"r1","granolaNote":"https://notes.granola.ai/d/x"}"#
            .write(to: root.appendingPathComponent(meeting + "/meeting.json"), atomically: true, encoding: .utf8)
        let renamed = try meetings.retitle(meeting, to: "Leads: Q4 plan")
        #expect(renamed == "Leads sync/2026-10-29 1630 Leads- Q4 plan")
        let node = try #require(meetings.tree().find(renamed))
        #expect(node.title == "Leads: Q4 plan" && node.startedAt != nil)
        let kept = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent(renamed + "/meeting.json"))) as? [String: String]
        #expect(kept?["recording"] == "r1" && kept?["granolaNote"] == "https://notes.granola.ai/d/x")
        #expect(throws: OatcakeError.self) { try meetings.retitle(renamed, to: "  ") }
    }

    @Test func eventsGoWhereTheirEarlierMeetingsAre() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-event-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        func meeting(_ rel: String, _ title: String, _ started: String, series: String? = nil) throws {
            let dir = root.appendingPathComponent(rel)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try #"{"title":"\#(title)","startedAt":"\#(started)"\#(series.map { #","series":"\#($0)""# } ?? "")}"#
                .write(to: dir.appendingPathComponent("meeting.json"), atomically: true, encoding: .utf8)
        }
        try meeting("Old/2026-10-05 1000 Weekly sync", "Weekly sync", "2026-10-05T10:00:00.000Z")
        try meeting("Team/2026-11-09 1000 Weekly sync", "Weekly Sync!", "2026-11-09T10:00:00.000Z")
        try meeting("2026-11-03 0900 Coffee", "Coffee", "2026-11-03T09:00:00.000Z")
        let meetings = Meetings(root: root)
        // No folder is called "Weekly sync", so it goes where the latest one is, recurring or not.
        #expect(try meetings.folderForEvent(title: "Weekly sync", recurring: true) == "Team")
        #expect(try meetings.folderForEvent(title: "weekly sync", recurring: false) == "Team")
        // The latest "Coffee" is at the top level, so no folder is made for it.
        #expect(try meetings.folderForEvent(title: "Coffee", recurring: true) == "")
        // A meeting recorded from another series with the same title isn't this event's.
        try meeting("Other/2026-11-16 1000 Weekly sync", "Weekly sync", "2026-11-16T10:00:00.000Z", series: "series-other")
        #expect(try meetings.folderForEvent(title: "Weekly sync", recurring: true, series: "series-weekly") == "Team")
        #expect(try meetings.folderForEvent(title: "Weekly sync", recurring: true, series: "series-other") == "Other")
        // A folder named like the event still comes first, and a new recurring event still gets its own.
        _ = try meetings.createFolder(in: "Team", named: "Weekly sync")
        #expect(try meetings.folderForEvent(title: "Weekly sync", recurring: false) == "Team/Weekly sync")
        #expect(try meetings.folderForEvent(title: "Board prep", recurring: true) == "Board prep")
        #expect(try meetings.folderForEvent(title: "One-off chat", recurring: false) == "")
    }

    @Test func searchesEveryMeetingsText() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-search-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        func write(_ rel: String, _ file: MeetingFile, _ text: String) throws {
            let dir = root.appendingPathComponent(rel)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try "{}".write(to: dir.appendingPathComponent("meeting.json"), atomically: true, encoding: .utf8)
            try text.write(to: dir.appendingPathComponent(file.rawValue), atomically: true, encoding: .utf8)
        }
        let sync = "Team/2026-11-09 1000 Weekly sync", review = "Design/2026-11-06 1400 Design review"
        try write(sync, .summary, "## Launch plan\n\nJane said the checklist is nearly done.\n")
        try write(sync, .transcript, "**[00:00] John:** Morning.\n\n**[12:34] Jane:** For the offsite in March I think that we could all meet up at the Café Lumière, if the budget allows.\n")
        try write(review, .notes, "- [02:10] Ask about the colour tokens\n")
        try write(review, .todo, "- [ ] Send the deck — Jane — [04:20]\n")
        let meetings = Meetings(root: root)
        let all = [(path: sync, label: "Weekly sync Team"), (path: review, label: "Design review Design")]

        // In a transcript, whatever the case or accents: the line, starting near the words, and its time.
        let cafe = meetings.search("cafe LUMIERE", in: all)
        #expect(cafe.map(\.path) == [sync])
        #expect(cafe.first?.file == .transcript && cafe.first?.stamp == "12:34")
        #expect(cafe.first?.line.hasPrefix("Jane: …") == true && cafe.first?.line.contains("meet up at the Café Lumière") == true)
        // A search for someone's name finds where they speak.
        #expect(meetings.search("john", in: all).first == SearchHit(path: sync, file: .transcript, line: "John: Morning.", stamp: "00:00"))
        // Notes and to-dos are looked through as well, and a line is shown as plain text.
        #expect(meetings.search("tokens", in: all).first?.file == .notes)
        #expect(meetings.search("deck", in: all).first == SearchHit(path: review, file: .todo, line: "Send the deck — Jane"))
        // Unless to-dos are turned off.
        #expect(meetings.search("deck", in: all, todos: false).isEmpty)
        #expect(meetings.search("tokens", in: all, todos: false).first?.file == .notes)
        // Words can be split between the title and the text, and every one of them is needed.
        #expect(meetings.search("weekly checklist", in: all).first == SearchHit(path: sync, file: .summary, line: "Jane said the checklist is nearly done."))
        #expect(meetings.search("weekly deck", in: all).isEmpty)
        // All in the title or folder: found, with no line to show.
        #expect(meetings.search("design review", in: all) == [SearchHit(path: review)])
        #expect(meetings.search("   ", in: all).isEmpty)
        // A file that changes is read again.
        try write(sync, .summary, "## Hiring\n\nThe zebra budget was agreed.\n")
        #expect(meetings.search("zebra", in: all).first?.line == "The zebra budget was agreed.")
        #expect(meetings.search("checklist", in: all).isEmpty)
        // A meeting that has moved is found where it is now.
        let moved = try meetings.move(sync, into: "Design")
        _ = meetings.tree()
        #expect(meetings.search("zebra", in: [(path: moved, label: "Weekly sync Design")]).map(\.path) == [moved])
        #expect(meetings.search("zebra", in: all).isEmpty)
    }

    /// A meeting's files are read in turn only until every word has been found in them. Words split
    /// between files are still a hit, shown at the first file with one of them, and one word in none
    /// of them is still no hit, however many files have the others.
    @Test func searchFindsWordsSplitBetweenFiles() throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        let rel = "Team/2026-11-09 1000 Weekly sync"
        try folder.write(rel, .summary, "- The budget was agreed.\n")
        try folder.write(rel, .todo, "- [ ] Book the venue — Jane Doe\n")
        try folder.write(rel, .notes, "- Ask about the zeppelin\n")
        try folder.write(rel, .transcript, "**[03:00] John Doe:** The zeppelin and the venue, then the budget.\n")
        let meetings = Meetings(root: folder.root)
        let all = [(path: rel, label: "Weekly sync Team")]
        let budget = meetings.search("budget zeppelin venue", in: all)
        #expect(budget.map(\.path) == [rel] && budget.first?.file == .summary && budget.first?.line.contains("budget was agreed") == true)
        #expect(meetings.search("venue zeppelin", in: all).first?.file == .todo)
        #expect(meetings.search("venue zeppelin", in: all, todos: false).first?.file == .notes)
        #expect(meetings.search("zeppelin then", in: all).first?.file == .notes)
        #expect(meetings.search("budget zeppelin venue lease", in: all).isEmpty)
        #expect(meetings.search("venue then", in: all, todos: false).first?.stamp == "03:00")
        // Part in the title, the rest in the last file.
        #expect(meetings.search("weekly john", in: all).first?.file == .transcript)
    }

    @Test func searchReadsPhrasesAndFilters() {
        // Words are split at spaces, and a phrase in straight or curly quotes is one term.
        #expect(SearchQuery("  launch   budget ").terms == ["launch", "budget"])
        #expect(SearchQuery(#"budget "launch date" Friday"#).terms == ["budget", "launch date", "Friday"])
        #expect(SearchQuery("“launch date” budget").terms == ["launch date", "budget"])
        // A quote left open runs to the end, so the results narrow as it's typed.
        #expect(SearchQuery(#"budget "launch da"#).terms == ["budget", "launch da"])
        // An empty phrase is nothing.
        #expect(SearchQuery("\"\" budget \" \"").terms == ["budget"])
        #expect(SearchQuery("\"\"").isEmpty)
        // A single quote or apostrophe is part of a word.
        #expect(SearchQuery("don't").terms == ["don't"])
        #expect(SearchQuery("don’t 'launch date'").terms == ["don’t", "'launch", "date'"])
        // folder: and with:, in any case, take a value in quotes when it has spaces.
        let filtered = SearchQuery(#"FOLDER:Team With:"Jane Doe" budget folder:“Leads sync”"#)
        #expect(filtered.terms == ["budget"] && filtered.folders == ["Team", "Leads sync"] && filtered.people == ["Jane Doe"])
        // Filters alone leave nothing to look for in the text: their meetings are listed at once.
        let alone = SearchQuery("with:jane")
        #expect(alone.terms.isEmpty && alone.people == ["jane"] && !alone.isEmpty && alone.missing(from: "Weekly sync").isEmpty)
        // A filter with no value is left out.
        let empty = SearchQuery("folder: with:\"\" budget")
        #expect(empty.terms == ["budget"] && empty.folders.isEmpty && empty.people.isEmpty)
        #expect(SearchQuery("with:").isEmpty)
        // Any other word with a colon in it is a word: a time, or one that only looks like a filter.
        #expect(SearchQuery("12:30").terms == ["12:30"])
        #expect(SearchQuery("re:launch :budget").terms == ["re:launch", ":budget"])
        // Find has no meetings to narrow, so a filter is a word there.
        #expect(SearchQuery(#"with:jane "launch date""#, filters: false).terms == ["with:jane", "launch date"])
    }

    @Test func searchFiltersByFolderAndPerson() {
        let led = TreeNode(name: "2026-11-09 1000 Weekly sync", path: "Team/Leads/2026-11-09 1000 Weekly sync", kind: .meeting,
                           participants: ["John Smith", "Jane Doe (Acme)"])
        let top = TreeNode(name: "2026-11-06 1400 Design review", path: "2026-11-06 1400 Design review", kind: .meeting,
                           participants: ["John Smith", "Joe Bloggs"])
        // A folder's own meetings and those in the folders inside it, in any case.
        #expect(SearchQuery("folder:team").admits(led) && SearchQuery("folder:LEADS").admits(led) && SearchQuery("folder:team/leads").admits(led))
        // A meeting's own name isn't its folder, and one at the top level is in no folder.
        #expect(!SearchQuery("folder:weekly").admits(led))
        #expect(!SearchQuery("folder:design").admits(top) && SearchQuery("with:joe").admits(top))
        // Part of a name will do, the company beside it too.
        #expect(SearchQuery("with:JANE").admits(led) && SearchQuery(#"with:"jane doe""#).admits(led) && SearchQuery("with:acme").admits(led))
        #expect(!SearchQuery("with:jane").admits(top))
        // Every filter has to hold: two people are both needed.
        #expect(SearchQuery("with:jane with:john").admits(led))
        #expect(!SearchQuery("with:jane with:joe").admits(led) && !SearchQuery("folder:team with:joe").admits(led))
        // Words alone leave every meeting in.
        #expect(SearchQuery("budget").admits(top))
    }

    @Test func searchFindsPhrasesWholeAndTitlesFirst() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-phrase-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        func write(_ rel: String, _ file: MeetingFile, _ text: String) throws {
            let dir = root.appendingPathComponent(rel)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try "{}".write(to: dir.appendingPathComponent("meeting.json"), atomically: true, encoding: .utf8)
            try text.write(to: dir.appendingPathComponent(file.rawValue), atomically: true, encoding: .utf8)
        }
        let sync = "Team/2026-11-09 1000 Weekly sync", planning = "Team/2026-11-05 1400 Planning", launch = "Product/2026-11-02 0900 Launch date"
        try write(sync, .transcript, "**[00:10] Jane:** The date of the launch has moved.\n\n**[01:20] John:** So the launch date is Friday now.\n")
        try write(planning, .summary, "The date for the launch is still to be agreed.\n")
        try write(launch, .summary, "Nothing was decided.\n")
        let meetings = Meetings(root: root)
        // Newest first, as the app lists them.
        let all = [(path: sync, label: "Weekly sync Team"), (path: planning, label: "Planning Team"), (path: launch, label: "Launch date Product")]

        // A phrase is found with its words together and in order, in the title or the text. The line
        // shown is the one with the phrase, not an earlier one with its words apart. The meeting
        // with it in its title comes first, though it's the oldest.
        #expect(meetings.search(#""launch date""#, in: all) == [
            SearchHit(path: launch),
            SearchHit(path: sync, file: .transcript, line: "John: So the launch date is Friday now.", stamp: "01:20"),
        ])
        #expect(meetings.search(#""date launch""#, in: all).isEmpty)
        // As words, the order doesn't matter, and those found by their title still come first.
        #expect(meetings.search("launch date", in: all).map(\.path) == [launch, sync, planning])
        #expect(meetings.search("LAUNCH “date for”", in: all).map(\.path) == [planning])
        // Filters are the caller's (SearchQuery.admits): alone, there's nothing to look for.
        #expect(meetings.search("with:jane", in: all).isEmpty)
    }

    /// A search whose task has been cancelled (the words changed while it ran) stops.
    @Test func cancelledSearchStops() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-cancel-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = root.appendingPathComponent("2026-11-09 1000 Weekly sync")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try "{}".write(to: dir.appendingPathComponent("meeting.json"), atomically: true, encoding: .utf8)
        try "Jane said the checklist is nearly done.\n".write(to: dir.appendingPathComponent("summary.md"), atomically: true, encoding: .utf8)
        let meetings = Meetings(root: root)
        let all = [(path: "2026-11-09 1000 Weekly sync", label: "Weekly sync")]
        #expect(meetings.search("checklist", in: all).count == 1)
        let search = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return meetings.search("checklist", in: all)
        }
        #expect(await search.value.isEmpty)
    }

    /// Searched on a thread of its own, away from the few Swift's tasks share, a search whose task has
    /// been cancelled (newer words typed) is still told so, and stops: there's no task there to ask.
    /// Told part-way, it stops at the next meeting.
    @Test func cancelledSearchOffTaskThreadsStops() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-cancel-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["2026-11-09 1000 Weekly sync", "2026-11-16 1000 Weekly sync"] {
            let dir = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try "{}".write(to: dir.appendingPathComponent("meeting.json"), atomically: true, encoding: .utf8)
            try "Jane said the checklist is nearly done.\n".write(to: dir.appendingPathComponent("summary.md"), atomically: true, encoding: .utf8)
        }
        let meetings = Meetings(root: root)
        let all = [(path: "2026-11-09 1000 Weekly sync", label: "Weekly sync"), (path: "2026-11-16 1000 Weekly sync", label: "Weekly sync")]
        #expect(await offTaskThreads(stoppable: { meetings.search("checklist", in: all, stopped: $0) }).count == 2)
        let search = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await offTaskThreads(stoppable: { meetings.search("checklist", in: all, stopped: $0) })
        }
        #expect(await search.value.isEmpty)
        var asked = 0
        #expect(meetings.search("checklist", in: all, stopped: { asked += 1; return asked > 1 }).map(\.path) == [all[0].path])
    }

    /// The tree is read again from meeting.json when it changes, though what it says is kept between reads.
    @Test func treeFollowsMeetingJSON() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-tree-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let rel = "Team/2026-11-09 1000 Weekly sync"
        let file = root.appendingPathComponent(rel).appendingPathComponent("meeting.json")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try #"{"title":"Weekly sync","startedAt":"2026-11-09T10:00:00.000Z"}"#.write(to: file, atomically: true, encoding: .utf8)
        let meetings = Meetings(root: root)
        #expect(meetings.tree().find(rel)?.title == "Weekly sync")
        #expect(meetings.tree() == meetings.tree())

        try #"{"title":"Weekly sync with Jane","startedAt":"2026-11-10T10:00:00.000Z","source":"granola"}"#.write(to: file, atomically: true, encoding: .utf8)
        let node = try #require(meetings.tree().find(rel))
        #expect(node.title == "Weekly sync with Jane" && node.granola && node.startedAt == parseISO("2026-11-10T10:00:00.000Z"))
        // Edited by hand into something unreadable, it's still a meeting.
        try "{".write(to: file, atomically: true, encoding: .utf8)
        #expect(meetings.tree().find(rel)?.kind == .meeting && meetings.tree().find(rel)?.title == nil)
        // Without meeting.json, it's a folder.
        try FileManager.default.removeItem(at: file)
        #expect(meetings.tree().find(rel)?.kind == .folder)
    }

    /// A tree as it's read finds a node by its path at once, and finds what looking through it level
    /// by level finds; a tree changed afterwards is looked through.
    @Test func findGivesWhatTheTreeHas() throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        for rel in ["2026-11-01 0900 Kickoff", "Team/2026-11-09 1000 Weekly sync", "Team/2026-11-02 1000 Weekly sync",
                    "Team/Leads/2026-11-03 1100 Leads sync", "Team 2/2026-11-04 1200 Café opening", "Clients/Acme/2026-11-05 1300 Pricing"] {
            try folder.write(rel, .summary, "Agreed.\n")
        }
        try FileManager.default.createDirectory(at: folder.root.appendingPathComponent("Empty/Inside"), withIntermediateDirectories: true)
        let tree = Meetings(root: folder.root).tree()
        // The same tree with its children set again, which leaves it to look level by level.
        var walked = tree
        walked.children = tree.children
        #expect(walked == tree)
        let paths = ([tree] + tree.allFolders + tree.allMeetings).map(\.path)
        #expect(paths.count == 14)
        let near = ["Team/", "Team//2026-11-09 1000 Weekly sync", "Te", "Team/Leads/", "Team/2026-11-09 1000 Weekly sync/summary.md",
                    "team", "Nowhere/2026-11-01 0900 Kickoff", "/Team", "Team 2/2026-11-04 1200 Cafe\u{301} opening"]
        for path in paths + near {
            #expect(tree.find(path) == walked.find(path), "\(path)")
        }
        #expect(paths.allSatisfy { tree.find($0)?.path == $0 })
        // Changed after it was read: what's gone isn't found.
        var changed = tree
        changed.children.removeAll { $0.name == "Team" }
        #expect(changed.find("Team/Leads/2026-11-03 1100 Leads sync") == nil && changed.find("Team") == nil)
        #expect(changed.find("Clients/Acme/2026-11-05 1300 Pricing")?.kind == .meeting)
    }

    /**
     * On a disk that keeps a file's modified time to the second (an external drive, a network share),
     * a second change within that second leaves the time as it was. What's kept of a meeting's files
     * between reads is still read again: here each change, by another program, in place or written
     * whole and renamed into place as Oatcake and the MCP server write, is given the first one's time.
     */
    @Test func aSecondChangeInTheSameSecondIsSeen() throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        let rel = "Team/2026-11-09 1000 Weekly sync"
        try folder.write(rel, .summary, "The budget was agreed.\n", meta: #"{"title":"Weekly sync"}"#)
        try folder.write(rel, .transcript, "**[00:01] Jane Doe:** The zebra crossing.\n")
        try folder.write(rel, .todo, "- [ ] Send the deck — Jane Doe\n")
        let dir = folder.root.appendingPathComponent(rel)
        let second = timespec(tv_sec: 1_793_000_000, tv_nsec: 0)
        func sameSecond(_ name: String) {
            var times = [second, second]
            #expect(utimensat(AT_FDCWD, dir.appendingPathComponent(name).path, &times, 0) == 0)
        }
        // In place: the same file, another size.
        func inPlace(_ name: String, _ text: String) throws {
            let handle = try FileHandle(forWritingTo: dir.appendingPathComponent(name))
            try handle.truncate(atOffset: 0)
            try handle.write(contentsOf: Data(text.utf8))
            try handle.close()
            sameSecond(name)
        }
        // Written whole and renamed into place: another file, the same size.
        func replaced(_ name: String, _ text: String) throws {
            try writeAtomic(dir.appendingPathComponent(name), text)
            sameSecond(name)
        }
        for name in ["summary.md", "transcript.md", "todo.md", "meeting.json"] { sameSecond(name) }
        let meetings = Meetings(root: folder.root)
        let all = { (tree: TreeNode) in tree.allMeetings.map { (path: $0.path, label: $0.title ?? $0.name) } }
        let todos = { meetings.allTodos().first { $0.path == rel }?.todo }
        var tree = meetings.tree()
        #expect(tree.find(rel)?.preview == "The budget was agreed." && tree.find(rel)?.title == "Weekly sync")
        #expect(meetings.search("zebra", in: all(tree)).count == 1 && todos() == "- [ ] Send the deck — Jane Doe\n")

        try inPlace("summary.md", "The pricing was agreed.\n")
        try inPlace("meeting.json", #"{"title":"Weekly sync with Jane"}"#)
        try inPlace("transcript.md", "**[00:01] Jane Doe:** The yak shaving.\n")
        try inPlace("todo.md", "- [x] Send the deck to Acme — Jane Doe\n")
        tree = meetings.tree()
        #expect(tree.find(rel)?.preview == "The pricing was agreed." && tree.find(rel)?.title == "Weekly sync with Jane")
        #expect(meetings.search("zebra", in: all(tree)).isEmpty && meetings.search("yak", in: all(tree)).count == 1)
        #expect(todos() == "- [x] Send the deck to Acme — Jane Doe\n")

        try replaced("summary.md", "The pricing was halted.\n")
        try replaced("meeting.json", #"{"title":"Weekly sync with John"}"#)
        try replaced("transcript.md", "**[00:01] Jane Doe:** The gnu shaving.\n")
        try replaced("todo.md", "- [ ] Send the deck to Acme — Jane Doe\n")
        tree = meetings.tree()
        #expect(tree.find(rel)?.preview == "The pricing was halted." && tree.find(rel)?.title == "Weekly sync with John")
        #expect(meetings.search("yak", in: all(tree)).isEmpty && meetings.search("gnu", in: all(tree)).count == 1)
        #expect(todos() == "- [ ] Send the deck to Acme — Jane Doe\n")
    }
}
