import Foundation
@testable import OatcakeCore
import Testing

@Suite struct FolderPageTests {
    /// A client's folder with two meetings of its own and one in each of two folders inside it (one
    /// dated only by its folder name, one with no date at all), a folder beside it whose name starts
    /// the same way, a meeting at the top level and your own list, read as the app reads them. You
    /// are John Doe.
    private func library() throws -> (folder: TestMeetings, tree: TreeNode, items: [TodoItem]) {
        let folder = TestMeetings()
        try folder.write("Clients/Acme/2026-11-26 1000 Weekly", .todo, """
            - [ ] Send the quote — Jane Doe — due Dec 10 2026
            - [x] Book the room — Joe Bloggs
            """, meta: #"{"title":"Weekly","startedAt":"2026-11-26T10:00:00.000Z","participants":["John Doe","Jane Doe (Acme)","Joe Bloggs"]}"#)
        try folder.write("Clients/Acme/2026-11-12 0900 Weekly", .todo, "- [ ] Review the contract — John\n",
                         meta: #"{"title":"Weekly","startedAt":"2026-11-12T09:00:00.000Z","participants":["John Doe","jane doe","Richard Roe"]}"#)
        // meeting.json without a start: the folder's name says when it was.
        try folder.write("Clients/Acme/Kick-off/2025-03-03 1400 Kick-off", .todo, "- [ ] Draw up the plan — Joe Bloggs — due Nov 30 2026\n",
                         meta: #"{"participants":["John Doe","Joe Bloggs","Voice 2"]}"#)
        // Nothing says when this one was.
        try folder.write("Clients/Acme/Socials/Notes from the pub", .summary, "Nothing much.",
                         meta: #"{"title":"Notes from the pub","participants":["Richard Roe"]}"#)
        try folder.write("Clients/Acme Two/2026-11-20 1000 Pitch", .todo, "- [ ] Send the deck — Jane Smith\n",
                         meta: #"{"title":"Pitch","startedAt":"2026-11-20T10:00:00.000Z","participants":["John Doe","Jane Smith"]}"#)
        try folder.write("2026-11-01 1000 Catch-up", .todo, "- [ ] Share the notes — Jane Doe\n",
                         meta: #"{"title":"Catch-up","startedAt":"2026-11-01T10:00:00.000Z","participants":["John Doe","Jane Doe"]}"#)
        try "- [ ] Chase the invoice — Jane Doe\n".write(to: folder.root.appendingPathComponent("todo.md"), atomically: true, encoding: .utf8)
        let meetings = Meetings(root: folder.root)
        let tree = meetings.tree()
        return (folder, tree, allTodoItems(meetings.allTodos(in: tree)))
    }

    private let kickOff = gregorian.date(from: DateComponents(year: 2025, month: 3, day: 3, hour: 14, minute: 0))

    @Test func countsTheMeetingsInTheFoldersInsideIt() throws {
        let (folder, tree, items) = try library()
        defer { folder.remove() }
        let page = folderPage("Clients/Acme", in: tree, items: items, myName: "John Doe")
        // Two of its own, as the sidebar and the list count them, and two in the folders inside it.
        #expect(page.meetings == 4 && page.inFoldersInside == 2 && !page.isEmpty)
        // "Acme Two" is a folder beside it, not inside it.
        #expect(!page.people.contains { $0.name == "Jane Smith" } && !page.open.contains { $0.todo.text == "Send the deck" })
        // A folder whose meetings are all in the folders inside it.
        let clients = folderPage("Clients", in: tree, items: items, myName: "John Doe")
        #expect(clients.meetings == 5 && clients.inFoldersInside == 5)
        // Those with no date, the newer meeting's first.
        #expect(clients.open.map(\.todo.text) == ["Draw up the plan", "Send the quote", "Send the deck", "Review the contract"])
        // A folder with none inside it.
        let kickOffPage = folderPage("Clients/Acme/Kick-off", in: tree, items: items, myName: "John Doe")
        #expect(kickOffPage.meetings == 1 && kickOffPage.inFoldersInside == 0)
    }

    /// The first and the last, by meeting.json's start or else the folder's name. A meeting with
    /// neither is counted, but has no say in when.
    @Test func whenTheFirstAndLastMeetingsWere() throws {
        let (folder, tree, items) = try library()
        defer { folder.remove() }
        let page = folderPage("Clients/Acme", in: tree, items: items, myName: "John Doe")
        #expect(page.first == kickOff && page.last == parseISO("2026-11-26T10:00:00.000Z"))
        let kickOffPage = folderPage("Clients/Acme/Kick-off", in: tree, items: items, myName: "John Doe")
        #expect(kickOffPage.first == kickOff && kickOffPage.last == kickOff)
        let socials = folderPage("Clients/Acme/Socials", in: tree, items: items, myName: "John Doe")
        #expect(socials.meetings == 1 && socials.first == nil && socials.last == nil)
    }

    /// The most meetings first, A–Z among equals, without you. A name is the newest meeting's
    /// spelling of it without the note in brackets, and counts once whatever its capitals. A voice
    /// nobody named ("Voice 2") is someone different in each meeting, so it isn't one of them.
    @Test func whoWasInItsMeetings() throws {
        let (folder, tree, items) = try library()
        defer { folder.remove() }
        let page = folderPage("Clients/Acme", in: tree, items: items, myName: "John Doe")
        #expect(page.people == [PersonCount(name: "Jane Doe", meetings: 2), PersonCount(name: "Joe Bloggs", meetings: 2),
                                PersonCount(name: "Richard Roe", meetings: 2)])
        // Someone else using Oatcake has you among the others, and themselves left out.
        let theirs = folderPage("Clients/Acme", in: tree, items: items, myName: "Jane Doe")
        #expect(theirs.people.first == PersonCount(name: "John Doe", meetings: 3) && !theirs.people.contains { $0.name == "Jane Doe" })
    }

    /// Open to-dos only, from its meetings and those inside it, earliest due first; not your own list's.
    @Test func whatsStillOpen() throws {
        let (folder, tree, items) = try library()
        defer { folder.remove() }
        let page = folderPage("Clients/Acme", in: tree, items: items, myName: "John Doe")
        #expect(page.open.map(\.todo.text) == ["Draw up the plan", "Send the quote", "Review the contract"])
        #expect(page.open.map(\.todo.owner) == ["Joe Bloggs", "Jane Doe", "John"])
        #expect(page.open.allSatisfy { !$0.todo.done && !$0.meeting.path.isEmpty })
    }

    @Test func todosAreLeftOutWhenTheyAreTurnedOff() throws {
        let (folder, tree, items) = try library()
        defer { folder.remove() }
        let page = folderPage("Clients/Acme", in: tree, items: items, myName: "John Doe", todos: false)
        #expect(page.open.isEmpty)
        #expect(page.meetings == 4 && page.people.count == 3 && page.last != nil)
    }

    @Test func aFolderThatIsntThereHasAnEmptyPage() throws {
        let (folder, tree, items) = try library()
        defer { folder.remove() }
        #expect(folderPage("Clients/Globex", in: tree, items: items, myName: "John Doe") == FolderPage())
        // A meeting isn't a folder.
        #expect(folderPage("2026-11-01 1000 Catch-up", in: tree, items: items, myName: "John Doe").isEmpty)
        // Before the Meetings folder has been read there's no tree.
        #expect(folderPage("Clients/Acme", in: nil, items: items, myName: "John Doe").isEmpty)
    }

    @Test func whatsInAFolder() {
        #expect(isInFolder("Clients/Acme/2026-11-26 1000 Weekly", "Clients/Acme"))
        #expect(isInFolder("Clients/Acme/Kick-off/2025-03-03 1400 Kick-off", "Clients/Acme"))
        #expect(!isInFolder("Clients/Acme Two/2026-11-20 1000 Pitch", "Clients/Acme"))
        #expect(!isInFolder("Clients/Acme", "Clients/Acme"))
        // The Meetings folder has every meeting, but not your own list.
        #expect(isInFolder("2026-11-01 1000 Catch-up", "") && !isInFolder("", ""))
    }
}
