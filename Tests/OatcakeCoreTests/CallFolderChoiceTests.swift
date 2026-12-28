import Foundation
@testable import OatcakeCore
import Testing

/// The folder Record a call opens on for a call, as its picker has it.
@Suite struct CallFolderChoiceTests {
    let tree = TreeNode(name: "", path: "", kind: .folder, children: [
        TreeNode(name: "Team", path: "Team", kind: .folder, children: [
            TreeNode(name: "2026-11-09 1000 Weekly sync", path: "Team/2026-11-09 1000 Weekly sync", kind: .meeting),
            TreeNode(name: "Hiring", path: "Team/Hiring", kind: .folder),
        ]),
        TreeNode(name: "Design", path: "Design", kind: .folder),
    ])

    /// A brief written for another folder than the one suggested takes that folder again, while the
    /// library has it; a brief written for the picker's Top level or New folder always does.
    @Test func theBriefsFolderIsTakenAgain() {
        #expect(folderTaken(suggested: "Team", brief: nil, tree: tree) == "Team")
        #expect(folderTaken(suggested: "Team", brief: ("Team", "Team"), tree: tree) == "Team")
        #expect(folderTaken(suggested: "Team", brief: ("Design", "Team"), tree: tree) == "Design")
        #expect(folderTaken(suggested: "Team", brief: ("Team/Hiring", "Team"), tree: tree) == "Team/Hiring")
        #expect(folderTaken(suggested: "Team", brief: (topLevel, "Team"), tree: tree) == topLevel)
        #expect(folderTaken(suggested: topLevel, brief: (newFolder, topLevel), tree: tree) == newFolder)
        // Not when the screen suggests another folder than it did then.
        #expect(folderTaken(suggested: "Design", brief: ("Team", "Team/Hiring"), tree: tree) == "Design")
    }

    /// A folder that's gone, a path that's a meeting rather than a folder, or no library read yet:
    /// the suggestion, but for the picker's own two choices, which are always there.
    @Test func notWhenTheBriefsFolderIsGone() {
        #expect(folderTaken(suggested: "Team", brief: ("Gone", "Team"), tree: tree) == "Team")
        #expect(folderTaken(suggested: "Team", brief: ("Team/2026-11-09 1000 Weekly sync", "Team"), tree: tree) == "Team")
        #expect(folderTaken(suggested: "Team", brief: ("Design", "Team"), tree: nil) == "Team")
        #expect(folderTaken(suggested: "Team", brief: (topLevel, "Team"), tree: nil) == topLevel)
        #expect(folderTaken(suggested: "Team", brief: (newFolder, "Team"), tree: nil) == newFolder)
    }

    /// A calendar call's earlier meetings are its series', whichever folder is chosen for it; a call
    /// with no event has those of the folder chosen, and none for the picker's Top level or New folder.
    @Test func earlierMeetingsByEventOrFolder() {
        let sync = "Team/2026-11-09 1000 Weekly sync"
        func event(_ title: String) -> CalendarEvent {
            CalendarEvent(id: "event-1", title: title, start: "2026-11-16T10:00:00.000Z", end: "2026-11-16T10:30:00.000Z", allDay: false, attendees: [])
        }
        #expect(earlierMeetingPaths(in: tree, folder: "Design", event: event("Weekly sync")) == [sync])
        #expect(earlierMeetingPaths(in: tree, folder: newFolder, event: event("Weekly sync")) == [sync])
        #expect(earlierMeetingPaths(in: tree, folder: "Team", event: event("Budget review")).isEmpty)
        #expect(earlierMeetingPaths(in: tree, folder: "Team", event: nil) == [sync])
        for folder in ["Design", topLevel, newFolder, ""] { #expect(earlierMeetingPaths(in: tree, folder: folder, event: nil).isEmpty) }
    }
}
