import Foundation
@testable import OatcakeCore
import Testing

/// People's notes: a Markdown file for each person with a page, in the People folder at the top of
/// the Meetings folder, which isn't a folder of meetings.
@Suite struct PeopleNotesTests {
    private func people(_ folder: TestMeetings) -> URL { folder.root.appendingPathComponent("People") }

    private func text(_ file: URL) -> String? { try? String(contentsOf: file, encoding: .utf8) }

    /// The names in the People folder, A–Z, hidden ones too.
    private func listed(_ folder: TestMeetings) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: people(folder).path)) ?? []).sorted()
    }

    private func put(_ folder: TestMeetings, _ name: String, _ content: String, modified: Date? = nil) throws {
        try FileManager.default.createDirectory(at: people(folder), withIntermediateDirectories: true)
        let file = people(folder).appendingPathComponent(name)
        try content.write(to: file, atomically: true, encoding: .utf8)
        if let modified { try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: file.path) }
    }

    /// A file's name is the person's without a note in brackets, made safe as a folder's is, and it's
    /// matched to them as people are told apart, whatever its capitals and accents.
    @Test func fileNamesAndKeys() {
        #expect(notesFileStem("Jane Smith (Acme)") == "Jane Smith")
        #expect(notesFileStem("  Jane   Smith ") == "Jane Smith")
        #expect(notesFileStem("AC/DC: Live") == "AC-DC- Live")
        #expect(notesFileStem(".Jane") == "Jane")
        #expect(notesFileStem("...") == "")
        #expect(notesKey("jane smith") == notesKey("Jane Smith") && notesKey("Jane Smith (Acme)") == notesKey("Jane Smith"))
        #expect(notesKey("Jane Doé") == notesKey("Jane Doe"))
        #expect(notesKey("John") != notesKey("John Smith"))
        // A conflicted copy's note in brackets lands on the person's key; iCloud's " 2" is someone else.
        #expect(notesKey("Jane Smith (Jane's conflicted copy 2026-12-12)") == notesKey("Jane Smith"))
        #expect(notesKey("Jane Smith 2") != notesKey("Jane Smith"))
        // Short enough for ".md" after it, and for the copy of typing kept beside it.
        let long = String(repeating: "é", count: 200)
        #expect((notesFileStem(long) + ".md").utf8.count <= 255)
        #expect(notesFileStem(notesFileStem(long)) == notesFileStem(long))
    }

    /// Everyone with a page: each person in a saved meeting and each voice Oatcake recognises. A label
    /// like "Voice 2" has none.
    @Test func everyoneWithAPage() throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        try folder.write("Team/2026-11-05 1400 Weekly sync", .transcript, "",
                         meta: #"{"participants":["John Doe","Jane Smith (Acme)","Voice 2","Several people","Call audio"]}"#)
        let tree = Meetings(root: folder.root).tree()
        let names = peopleWithPages(in: tree, voices: ["Joe Bloggs", "Jane Smith", "Voice 3"])
        #expect(Set(names) == ["John Doe", "Jane Smith", "Joe Bloggs"])
    }

    /// Each gets a file holding only "## Notes", in a People folder made for them; a second pass
    /// makes none again, and a file deleted in Finder comes back, empty.
    @Test func filesAreMadeForEveryone() throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        let notes = PeopleNotes(root: folder.root)
        #expect(notes.make(for: ["John Doe", "Jane Smith", "jane smith", "Voice 2", "..."]) == .made(["John Doe.md", "Jane Smith.md"]))
        #expect(listed(folder) == ["Jane Smith.md", "John Doe.md"])
        #expect(text(people(folder).appendingPathComponent("Jane Smith.md")) == "## Notes\n")
        #expect(notes.make(for: ["John Doe", "Jane Smith"]) == .made([]))
        try FileManager.default.removeItem(at: people(folder).appendingPathComponent("Jane Smith.md"))
        #expect(notes.make(for: ["John Doe", "Jane Smith"]) == .made(["Jane Smith.md"]))
        #expect(text(people(folder).appendingPathComponent("Jane Smith.md")) == "## Notes\n")
    }

    /// What's there is never written over, whatever it is: a file under another spelling, one that
    /// can't be read, a placeholder for one iCloud hasn't downloaded, or a folder of that name.
    @Test func neverWrittenOver() throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        try put(folder, "jane smith.md", "## Notes\n\nLikes tea.\n")
        try put(folder, "Richard Roe.md", "## Notes\n\nPrivate.\n")
        try put(folder, ".John Doe.md.icloud", "placeholder")
        try FileManager.default.createDirectory(at: people(folder).appendingPathComponent("Joe Bloggs.md"), withIntermediateDirectories: true)
        let unreadable = people(folder).appendingPathComponent("Richard Roe.md")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: unreadable.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: unreadable.path) }

        let notes = PeopleNotes(root: folder.root)
        #expect(notes.make(for: ["Jane Smith", "Richard Roe", "John Doe", "Joe Bloggs", "Jane Doe"]) == .made(["Jane Doe.md"]))
        #expect(listed(folder) == [".John Doe.md.icloud", "Jane Doe.md", "Joe Bloggs.md", "Richard Roe.md", "jane smith.md"])
        #expect(text(people(folder).appendingPathComponent("jane smith.md")) == "## Notes\n\nLikes tea.\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: unreadable.path)
        #expect(text(unreadable) == "## Notes\n\nPrivate.\n")
    }

    /// Nothing is made in a People folder that can't be written, and nothing is left behind trying.
    @Test func notMadeWhereTheFolderCantBeWritten() throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        try FileManager.default.createDirectory(at: people(folder), withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: people(folder).path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: people(folder).path) }
        #expect(PeopleNotes(root: folder.root).make(for: ["Jane Smith"]) == .cannotWrite)
        #expect(listed(folder).isEmpty)
        // Nor without a Meetings folder: it isn't made again by this.
        let gone = PeopleNotes(root: folder.root.appendingPathComponent("Gone"))
        #expect(gone.state() == .noMeetingsFolder && gone.make(for: ["Jane Smith"]) == .off)
        #expect(!FileManager.default.fileExists(atPath: folder.root.appendingPathComponent("Gone").path))
    }

    /// A People folder that holds meetings, at any depth, or is one, isn't taken over: notes are off,
    /// nothing is made in it, and it stays a folder of meetings in the tree. One that holds only
    /// folders with no meetings in them is the notes' folder.
    @Test func aPeopleFolderOfMeetingsIsLeftAlone() throws {
        for meeting in ["people/2026-11-05 1400 Weekly sync", "People/Team/2026-11-05 1400 Weekly sync", "People"] {
            let folder = TestMeetings()
            defer { folder.remove() }
            try folder.write(meeting, .transcript, "", meta: #"{"title":"Weekly sync"}"#)
            let notes = PeopleNotes(root: folder.root)
            let name = String(meeting.prefix { $0 != "/" })
            #expect(notes.state() == .heldByMeetings(name))
            #expect(notes.make(for: ["Jane Smith"]) == .off && notes.files().isEmpty)
            let tree = Meetings(root: folder.root).tree()
            #expect(tree.children.map(\.name) == [name] && tree.allMeetings.count == 1)
            #expect(peopleNotesHeldBy(tree) == name)
        }
        let folder = TestMeetings()
        defer { folder.remove() }
        try FileManager.default.createDirectory(at: people(folder).appendingPathComponent("Old"), withIntermediateDirectories: true)
        #expect(PeopleNotes(root: folder.root).state() == .on)
        #expect(Meetings(root: folder.root).tree().children.isEmpty)
    }

    /// The notes' folder isn't one of meetings: the tree (the sidebar and folder pages), the MCP
    /// server's tools and the folder a call is recorded into all leave it out, whatever its capitals,
    /// and Oatcake won't make, rename or move a folder to that name at the top level. Below it, it's an
    /// ordinary name.
    @Test func thePeopleFolderIsntAFolderOfMeetings() throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        try folder.write("Team/2026-11-05 1400 Weekly sync", .transcript, "", meta: #"{"title":"Weekly sync"}"#)
        try folder.write("Team/People/2026-11-06 1400 People", .transcript, "", meta: #"{"title":"People"}"#)
        let meetings = Meetings(root: folder.root)
        _ = PeopleNotes(root: folder.root).make(for: ["Jane Smith"])
        let tree = meetings.tree()
        #expect(tree.children.map(\.name) == ["Team"] && peopleNotesHeldBy(tree) == nil)
        #expect(tree.find("People") == nil && folderPage("People", in: tree, items: [], myName: "John Doe") == FolderPage())
        #expect(matchingFolder("People", in: tree) == "Team/People")

        let mcp = try MeetingMCP(root: folder.root, approved: nil)
        let browsed = try #require(mcp.call("browse_meetings", [:]))
        #expect(browsed["folders"] as? [String] == ["Team", "Team/People"])
        #expect((browsed["meetings"] as? [[String: Any]])?.count == 2)

        // Refused while there's no People folder yet, too: what's there already would refuse them anyway.
        let bare = TestMeetings()
        defer { bare.remove() }
        try bare.write("Team/People/2026-11-06 1400 People", .transcript, "", meta: #"{"title":"People"}"#)
        let library = Meetings(root: bare.root)
        for name in ["People", "people", " PEOPLE "] {
            #expect(throws: OatcakeError.self) { try library.createFolder(in: "", named: name) }
            #expect(throws: OatcakeError.self) { try library.rename("Team", to: name) }
        }
        #expect(throws: OatcakeError.self) { try library.move("Team/People", into: "") }
        #expect(try library.createFolder(in: "Team", named: "Clients") == "Team/Clients")
        #expect(try library.rename("Team/People", to: "People") == "Team/People")
        #expect(!FileManager.default.fileExists(atPath: bare.root.appendingPathComponent("People").path))

        // A recurring call called "People" with no folder of its own is recorded at the top level.
        let elsewhere = TreeNode(name: "", path: "", kind: .folder)
        #expect(suggestedFolder(forCall: "People", recurring: true, in: elsewhere) == .topLevel)
        #expect(newFolderChoice(event: nil, typedTitle: "people") == nil)
        #expect(newFolderChoice(event: ("People", .topLevel), typedTitle: "") == nil)
        let empty = TestMeetings()
        defer { empty.remove() }
        #expect(try Meetings(root: empty.root).folderForEvent(title: "People", recurring: true) == "")
        #expect(!FileManager.default.fileExists(atPath: empty.root.appendingPathComponent("People").path))
    }

    /// Files whose names start with a dot (but for iCloud's placeholder for one), copies of typing kept
    /// beside a file, and anything that isn't Markdown aren't people.
    @Test func whatIsntAPerson() throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        for name in [".DS_Store", ".Jane Smith.md.tmp", "Jane Smith (your version).md", "Jane Smith (your version 2).md", "list.txt", "Jane Smith.md"] {
            try put(folder, name, "## Notes\n")
        }
        try put(folder, ".John Doe.md.icloud", "")
        let files = PeopleNotes(root: folder.root).files()
        #expect(files.map(\.name).sorted() == ["Jane Smith.md", "John Doe.md"])
        #expect(files.first { $0.name == "John Doe.md" }?.unreadable == true)
        #expect(throws: OatcakeError.self) { try PeopleNotes(root: folder.root).read(try #require(files.first { $0.name == "John Doe.md" })) }
    }

    /// Two files for one person (a sync's conflicted copy) are both theirs, newest first; iCloud's
    /// "Jane Smith 2.md" is someone else's, and a person of its own on the People page.
    @Test func conflictCopies() throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        try put(folder, "Jane Smith.md", "## Notes\n\nOne.\n", modified: day)
        try put(folder, "Jane Smith (Jane's conflicted copy 2026-12-12).md", "## Notes\n\nTwo.\n", modified: day.addingTimeInterval(60))
        try put(folder, "Jane Smith 2.md", "## Notes\n\nThree.\n", modified: day.addingTimeInterval(120))
        let notes = PeopleNotes(root: folder.root)
        #expect(notes.files(for: "jane smith").map(\.name) == ["Jane Smith (Jane's conflicted copy 2026-12-12).md", "Jane Smith.md"])
        #expect(notes.files(for: "Jane Smith 2").map(\.name) == ["Jane Smith 2.md"])
        #expect(try notes.files(for: "Jane Smith").map { try notes.read($0) } == ["## Notes\n\nTwo.\n", "## Notes\n\nOne.\n"])

        // The People page lists anyone with a file, once for each person.
        let listed = OatcakeCore.people(in: nil, voices: [], items: [], myName: "John Doe", notes: notes.files().map(\.person))
        #expect(listed.map(\.name).sorted() == ["Jane Smith", "Jane Smith 2"] && listed.allSatisfy { $0.meetings == 0 })
    }

    /// Typing is written over the file only as it was read. Changed meanwhile, it goes beside it as
    /// "(your version).md", and then "(your version 2).md". A file Oatcake made meanwhile in place of
    /// none counts as unchanged. One that can't be read isn't written over.
    @Test func typingIsSavedOrSetAside() throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        let notes = PeopleNotes(root: folder.root)
        _ = notes.make(for: ["Jane Smith"])
        let file = people(folder).appendingPathComponent("Jane Smith.md")
        #expect(try notes.write("Jane Smith.md", "## Notes\n\nLikes tea.\n", ifUnchangedFrom: "## Notes\n"))
        #expect(text(file) == "## Notes\n\nLikes tea.\n")
        #expect(try !notes.write("Jane Smith.md", "## Notes\n\nLikes coffee.\n", ifUnchangedFrom: "## Notes\n"))
        #expect(text(file) == "## Notes\n\nLikes tea.\n")
        #expect(try notes.setAside("Jane Smith.md", "## Notes\n\nLikes coffee.\n") == "Jane Smith (your version).md")
        #expect(try notes.setAside("Jane Smith.md", "Again.\n") == "Jane Smith (your version 2).md")
        #expect(text(people(folder).appendingPathComponent("Jane Smith (your version).md")) == "## Notes\n\nLikes coffee.\n")
        #expect(notes.files().map(\.name) == ["Jane Smith.md"])

        // Typed for someone with no file, which the next pass made meanwhile.
        _ = notes.make(for: ["John Doe"])
        #expect(try notes.write("John Doe.md", "## Notes\n\nTall.\n", ifUnchangedFrom: ""))
        #expect(text(people(folder).appendingPathComponent("John Doe.md")) == "## Notes\n\nTall.\n")

        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }
        #expect(throws: OatcakeError.self) { try notes.write("Jane Smith.md", "Over it.\n", ifUnchangedFrom: "") }
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        #expect(text(file) == "## Notes\n\nLikes tea.\n")
        // A name that's a path, or hidden, isn't one of the People folder's files.
        #expect(throws: OatcakeError.self) { try notes.write("../Jane Smith.md", "x", ifUnchangedFrom: "") }
        #expect(throws: OatcakeError.self) { try notes.write(".Jane Smith.md", "x", ifUnchangedFrom: "") }
    }

    /// What's typed and not saved yet is kept by the app, so quitting writes it too: written over its
    /// file as it was read, or else beside it.
    @Test func typingWaitingToBeSaved() throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        let notes = PeopleNotes(root: folder.root)
        _ = notes.make(for: ["Jane Smith", "John Doe"])
        var edits = PeopleNoteEdits()
        edits.typed("## Notes\n\nA", in: "Jane Smith.md", before: "## Notes\n", under: folder.root)
        edits.typed("## Notes\n\nAb", in: "Jane Smith.md", before: "## Notes\n\nA", under: folder.root)
        edits.typed("## Notes\n\nTall.\n", in: "John Doe.md", before: "## Notes\n", under: folder.root)
        #expect(edits.text(in: "Jane Smith.md", under: folder.root) == "## Notes\n\nAb" && edits.isWaiting(under: folder.root))
        try "## Notes\n\nChanged in Finder.\n".write(to: people(folder).appendingPathComponent("John Doe.md"), atomically: true, encoding: .utf8)
        let outcomes = edits.save(to: notes)
        #expect(outcomes == [.setAside("John Doe.md", "John Doe (your version).md")])
        #expect(edits.waiting.isEmpty)
        #expect(text(people(folder).appendingPathComponent("Jane Smith.md")) == "## Notes\n\nAb")
        #expect(text(people(folder).appendingPathComponent("John Doe.md")) == "## Notes\n\nChanged in Finder.\n")
    }

    /// Typing is kept with the Meetings folder it was typed in. After another is chosen, what couldn't
    /// be saved isn't written into, beside or over the file of that name in the new one, nor shown
    /// there; it's still there to be asked about on quitting, and goes back where it was typed once
    /// its folder is chosen again.
    @Test func typingStaysWithItsMeetingsFolder() throws {
        let old = TestMeetings(), new = TestMeetings()
        defer { old.remove(); new.remove() }
        let before = PeopleNotes(root: old.root), after = PeopleNotes(root: new.root)
        _ = before.make(for: ["Jane Smith"])
        _ = after.make(for: ["Jane Smith"])
        let file = people(old).appendingPathComponent("Jane Smith.md")
        var edits = PeopleNoteEdits()
        edits.typed("## Notes\n\nTyped in the old one.\n", in: "Jane Smith.md", before: "## Notes\n", under: old.root)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }
        #expect(edits.save(to: before).count == 1 && edits.hasFailed)

        // Another Meetings folder chosen.
        #expect(edits.save(to: after).isEmpty)
        #expect(listed(new) == ["Jane Smith.md"] && text(people(new).appendingPathComponent("Jane Smith.md")) == "## Notes\n")
        #expect(edits.text(in: "Jane Smith.md", under: new.root) == nil && !edits.isWaiting(under: new.root))
        #expect(edits.hasFailed && edits.text(in: "Jane Smith.md", under: old.root) == "## Notes\n\nTyped in the old one.\n")
        #expect(edits.hasFailed(under: old.root) && !edits.hasFailed(under: new.root))
        // Typing in the new one is its own.
        edits.typed("## Notes\n\nTyped in the new one.\n", in: "Jane Smith.md", before: "## Notes\n", under: new.root)
        #expect(edits.save(to: after).isEmpty && text(people(new).appendingPathComponent("Jane Smith.md")) == "## Notes\n\nTyped in the new one.\n")

        // The old one chosen again, and its file readable: it's written there.
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        #expect(edits.save(to: before).isEmpty && !edits.hasFailed && edits.waiting.isEmpty)
        #expect(text(file) == "## Notes\n\nTyped in the old one.\n")
    }

    /// Renaming a voice renames its person's file, unless the new name has notes already: then both
    /// stay. A file for the new name with nothing written in it (everyone with a page has one) gives way.
    @Test func renamingAVoiceRenamesItsFile() throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        let notes = PeopleNotes(root: folder.root)
        try put(folder, "John.md", "## Notes\n\nJohn's.\n")
        #expect(notes.rename("John", to: "John Smith") == .renamed(from: "John.md", to: "John Smith.md"))
        #expect(listed(folder) == ["John Smith.md"] && text(people(folder).appendingPathComponent("John Smith.md")) == "## Notes\n\nJohn's.\n")

        try put(folder, "Jane.md", "## Notes\n\nJane's.\n")
        try put(folder, "Jane Doe.md", "## Notes\n\nJane Doe's.\n")
        #expect(notes.rename("Jane", to: "Jane Doe (Acme)") == .kept(old: "Jane.md", new: "Jane Doe.md"))
        #expect(text(people(folder).appendingPathComponent("Jane.md")) == "## Notes\n\nJane's.\n")
        #expect(text(people(folder).appendingPathComponent("Jane Doe.md")) == "## Notes\n\nJane Doe's.\n")
        // Only capitals or a note in brackets: still their file. Nobody's file: nothing to rename.
        #expect(notes.rename("john smith", to: "John Smith (Acme)") == .none)
        #expect(notes.rename("Joe Bloggs", to: "Joe") == .none)
        #expect(listed(folder) == ["Jane Doe.md", "Jane.md", "John Smith.md"])
    }

    /// The new name's file, made for them and never written in, gives way to the notes renamed onto it,
    /// whatever its spelling. One with notes in it, in any copy of it, or that can't be read, doesn't.
    @Test func renamingOntoAnEmptyFile() throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        let notes = PeopleNotes(root: folder.root)
        try put(folder, "John.md", "## Notes\n\nJohn's.\n")
        try put(folder, "John Smith.md", "## Notes\n")
        #expect(notes.rename("John", to: "John Smith") == .renamed(from: "John.md", to: "John Smith.md"))
        #expect(listed(folder) == ["John Smith.md"] && text(people(folder).appendingPathComponent("John Smith.md")) == "## Notes\n\nJohn's.\n")

        try put(folder, "Joe.md", "## Notes\n\nJoe's.\n")
        try put(folder, "joe bloggs.md", "## Notes\n\n")
        #expect(notes.rename("Joe", to: "Joe Bloggs") == .renamed(from: "Joe.md", to: "Joe Bloggs.md"))
        #expect(listed(folder) == ["Joe Bloggs.md", "John Smith.md"] && text(people(folder).appendingPathComponent("Joe Bloggs.md")) == "## Notes\n\nJoe's.\n")

        // A copy of the new name's file with notes in it: both stay, and nothing goes.
        try put(folder, "Jane.md", "## Notes\n\nJane's.\n")
        try put(folder, "Jane Doe.md", "## Notes\n")
        try put(folder, "Jane Doe (conflicted copy).md", "## Notes\n\nJane Doe's.\n")
        #expect(notes.rename("Jane", to: "Jane Doe") == .kept(old: "Jane.md", new: "Jane Doe (conflicted copy).md"))
        #expect(listed(folder).filter { $0.hasPrefix("Jane") } == ["Jane Doe (conflicted copy).md", "Jane Doe.md", "Jane.md"])

        // One that can't be read isn't taken for empty.
        try put(folder, "Richard.md", "## Notes\n\nRichard's.\n")
        try put(folder, "Richard Roe.md", "## Notes\n")
        let unreadable = people(folder).appendingPathComponent("Richard Roe.md")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: unreadable.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: unreadable.path) }
        #expect(notes.rename("Richard", to: "Richard Roe") == .kept(old: "Richard.md", new: "Richard Roe.md"))
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: unreadable.path)
        #expect(text(people(folder).appendingPathComponent("Richard.md")) == "## Notes\n\nRichard's.\n")

        // Nothing written under the old name: nothing to carry over, and nothing to say.
        try put(folder, "Jane Smith.md", "## Notes\n\nJane Smith's.\n")
        try put(folder, "Jane S.md", "## Notes\n")
        #expect(notes.rename("Jane S", to: "Jane Smith") == .none)
        #expect(text(people(folder).appendingPathComponent("Jane Smith.md")) == "## Notes\n\nJane Smith's.\n")
    }

    /// Empty notes (a new file's heading, or only blank lines and headings) have nothing to give.
    @Test func emptyNotes() {
        #expect(notesAreEmpty("## Notes\n") && notesAreEmpty("") && notesAreEmpty("  \n## Notes\n\n# Jane\n  \n"))
        #expect(!notesAreEmpty("## Notes\n\nLikes tea.") && !notesAreEmpty("Likes tea."))
    }

    // MARK: - What the model is given

    /// Everyone has a file, most with only their heading: Ask keeps no room for notes until some are
    /// written, and never more than what's written, so it doesn't ask the model for a bigger window
    /// for nothing.
    @Test func askKeepsRoomOnlyForWrittenNotes() throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        let notes = PeopleNotes(root: folder.root)
        _ = notes.make(for: ["Jane Smith", "John Smith", "Joe Bloggs"])
        #expect(askNotesRoom(notes, cap: 2_000, left: 10_000, heading: "Notes") == 0)
        try put(folder, "Jane Smith.md", "## Notes\n\nPrefers mornings.\n")
        let room = askNotesRoom(notes, cap: 2_000, left: 10_000, heading: "Notes")
        #expect(room > 0 && room < 100)
        try put(folder, "John Smith.md", "## Notes\n\n" + String(repeating: "Runs the partner programme. ", count: 600))
        #expect(askNotesRoom(notes, cap: 2_000, left: 10_000, heading: "Notes") == 2_000)
        #expect(askNotesRoom(notes, cap: 2_000, left: 500, heading: "Notes") == 500)
        #expect(askNotesRoom(notes, cap: 2_000, left: -10, heading: "Notes") == 0)
    }

    private func meta(_ title: String, _ day: String, _ people: String) -> String {
        #"{"title":"\#(title)","startedAt":"\#(localISO("2026-\(day) 10:00"))","participants":[\#(people)]}"#
    }

    /// Ask is given the notes of the people in the meetings it reads, and of anyone the question
    /// names, after the meetings: never your own from a meeting, never an empty file, and nobody else's.
    @Test func askReadsTheNotes() async throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        let sync = "Team/2026-11-09 1000 Weekly sync"
        try folder.write(sync, .transcript, "**[12:34] Jane Smith:** I will book the café.\n",
                         meta: meta("Weekly sync", "11-09", #""John Doe","Jane Smith","Voice 2""#))
        try put(folder, "Jane Smith.md", "## Notes\n\nPrefers mornings.\nHas a dog called Rex.\n")
        try put(folder, "John Doe.md", "## Notes\n\nMy own notes.\n")
        try put(folder, "Joe Bloggs.md", "## Notes\n\nRuns the Leeds office.\n")
        try put(folder, "Richard Roe.md", "## Notes\n")
        try put(folder, "Jane Doe.md", "## Notes\n\nNot in this.\n")
        let server = try await StandIn.model { _ in "Mornings, from your notes." }
        var config = server.config
        config.outputDir = folder.root.path
        _ = try await OatcakeCore.ask(config, meeting: sync, question: "Should I ask Joe Bloggs and Richard Roe along?", scope: .thisMeeting)
        let given = try #require(server.requests.last).messages.user
        let notesAt = try #require(given.range(of: "Notes John Doe keeps on people")).lowerBound
        #expect(given.range(of: "I will book the café")!.lowerBound < notesAt)
        #expect(given.contains("Notes on Jane Smith:\n## Notes\n\nPrefers mornings.\nHas a dog called Rex."))
        #expect(given.contains("Notes on Joe Bloggs:\n## Notes\n\nRuns the Leeds office."))
        #expect(!given.contains("My own notes") && !given.contains("Notes on Richard Roe") && !given.contains("Not in this"))
        #expect(given.hasSuffix("Question: Should I ask Joe Bloggs and Richard Roe along?"))

        // With nobody's notes to give, nothing is said of them.
        try put(folder, "Jane Smith.md", "## Notes\n")
        try put(folder, "Joe Bloggs.md", "\n")
        _ = try await OatcakeCore.ask(config, meeting: sync, question: "Who books the café?", scope: .thisMeeting)
        #expect(!(try #require(server.requests.last).messages.user.contains("Notes John Doe keeps")))
    }

    /// However long they are, the notes are given no more than their share of the model's room, each
    /// person an equal part of it, cut after a whole line.
    @Test func askKeepsTheNotesToTheirShare() async throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        let sync = "Team/2026-11-09 1000 Weekly sync"
        try folder.write(sync, .transcript, "**[12:34] Jane Smith:** Morning.\n",
                         meta: meta("Weekly sync", "11-09", #""John Doe","Jane Smith","Joe Bloggs""#))
        for name in ["Jane Smith", "Joe Bloggs"] {
            try put(folder, "\(name).md", "## Notes\n\n" + (0..<2_000).map { "- \(name), line \($0), says a good deal about the office move.\n" }.joined())
        }
        let server = try await StandIn.model { _ in "Fine." }
        var config = server.config
        config.outputDir = folder.root.path
        _ = try await OatcakeCore.ask(config, meeting: sync, question: "How is the move going?", scope: .thisMeeting)
        let given = try #require(server.requests.last).messages.user
        let notes = String(given[try #require(given.range(of: "Notes John Doe keeps on people")).lowerBound...])
        let share = peopleNotesTokens(largestContext(config.llm))
        #expect(share >= 1_200 && share <= 2_000)
        // Cut by their bytes (fitted), so that's what they're held to.
        #expect(notes.utf8.count <= LocalModels.bytes(forTokens: share + 100))
        #expect(notes.contains("- Jane Smith, line 0,") && notes.contains("- Joe Bloggs, line 0,") && !notes.contains("line 1999"))
    }

    /// A call's brief is given the notes of the people invited to it and of those in the earlier
    /// meetings it's written from, after the meetings. Empty ones, yours and anyone else's aren't.
    @Test func aBriefReadsTheNotes() async throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        let latest = "Team/2026-11-09 1000 Weekly sync"
        try folder.write(latest, .summary, "## Offsite\n- The offsite is in March.\n", meta: meta("Weekly sync", "11-09", #""John Doe","Jane Smith""#))
        try put(folder, "Jane Smith.md", "## Notes\n\nAsk about the offsite venue.\n")
        try put(folder, "Joe Bloggs.md", "## Notes\n\nNew to the team.\n")
        try put(folder, "John Doe.md", "## Notes\n\nMine.\n")
        try put(folder, "Richard Roe.md", "## Notes\n")
        try put(folder, "Jane Doe.md", "## Notes\n\nNot invited.\n")
        let server = try await StandIn.model { _ in "## Agreed last time\n- March [M1].\n\n## Still open\n- The venue (your notes)." }
        var config = server.config
        config.outputDir = folder.root.path
        _ = try await callBrief(config, from: [latest], invitees: ["Joe Bloggs", "Richard Roe"])
        let given = try #require(server.requests.last).messages.user
        #expect(given.hasPrefix("[M1] Weekly sync"))
        #expect(given.contains("Notes John Doe keeps on the people in this call"))
        #expect(given.contains("Notes on Joe Bloggs:\n## Notes\n\nNew to the team.") && given.contains("Notes on Jane Smith:\n## Notes\n\nAsk about the offsite venue."))
        #expect(!given.contains("Mine.") && !given.contains("Richard Roe") && !given.contains("Not invited"))
        #expect(given.hasSuffix("Write the brief."))

        // Long notes are kept to their share, as Ask keeps them.
        try put(folder, "Joe Bloggs.md", "## Notes\n\n" + (0..<2_000).map { "- Line \($0) about the new team.\n" }.joined())
        _ = try await callBrief(config, from: [latest], invitees: ["Joe Bloggs"])
        let long = try #require(server.requests.last).messages.user
        let notes = String(long[try #require(long.range(of: "Notes John Doe keeps on the people")).lowerBound...])
        #expect(notes.utf8.count <= LocalModels.bytes(forTokens: peopleNotesTokens(largestContext(config.llm)) + 100) && !notes.contains("Line 1999"))

        // A People folder of meetings: notes are off, and none are given.
        try folder.write("People/2026-11-01 1000 Intro", .transcript, "", meta: meta("Intro", "11-01", #""John Doe""#))
        _ = try await callBrief(config, from: [latest], invitees: ["Joe Bloggs"])
        #expect(!(try #require(server.requests.last).messages.user.contains("Notes John Doe keeps")))
    }
}
