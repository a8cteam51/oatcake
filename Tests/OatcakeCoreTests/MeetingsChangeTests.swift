import Foundation
@testable import OatcakeCore
import Testing

/// What a read of the Meetings folder says changed (MeetingsChange), and whether that touches what a
/// view shows: the open meeting is read again only for a change to it, a call's brief only for a
/// change to its earlier meetings or to what they're chosen by, and anything may have changed when
/// that can't be told.
@Suite struct MeetingsChangeTests {
    private let weekly = "Team/2026-11-09 1000 Weekly sync"
    private let nextWeek = "Team/2026-11-16 1000 Weekly sync"

    /// A read after `old` that was told of `paths`, the tree unchanged.
    private func told(_ paths: Set<String>?, after old: MeetingsChange = MeetingsChange()) -> MeetingsChange {
        old.next(told: paths, tree: TreeChanges())
    }

    @Test func aMeetingIsTouchedByAChangeInItOrToAFolderItsIn() {
        let start = MeetingsChange()
        #expect(told(["\(weekly)/summary.md"]).touches([weekly], since: start))
        #expect(told([weekly]).touches([weekly], since: start))
        // The Mac's disks don't mind the case a name is in.
        #expect(told(["team/2026-11-09 1000 weekly sync/summary.md"]).touches([weekly], since: start))
        // Its folder renamed or moved, or the Meetings folder itself.
        #expect(told(["Team"]).touches([weekly], since: start))
        #expect(told([""]).touches([weekly], since: start))
        // Another meeting, one whose name starts the same, and a file beside it.
        #expect(!told(["\(nextWeek)/summary.md"]).touches([weekly], since: start))
        #expect(!told(["\(weekly) 2/summary.md"]).touches([weekly], since: start))
        #expect(!told(["Team/todo.md", "todo.md"]).touches([weekly], since: start))
        // A folder shown is touched by anything in it.
        #expect(told(["\(nextWeek)/transcript.md"]).touches(["Team"], since: start))
        #expect(!told(["\(weekly)/summary.md"]).touches([String](), since: start))
    }

    /// When in doubt, it's read again: macOS couldn't name what changed, or a read came in between
    /// that the view didn't see.
    @Test func anythingIsTouchedWhenWhatChangedIsntKnown() {
        let start = MeetingsChange()
        #expect(told(nil).touches([weekly], since: start))
        #expect(start.next(told: [], tree: nil).touches([weekly], since: start))
        let first = told(["\(nextWeek)/summary.md"], after: start)
        let second = told(["\(nextWeek)/notes.md"], after: first)
        #expect(!second.touches([weekly], since: first))
        #expect(second.touches([weekly], since: start))
        // The same change seen again touches nothing.
        #expect(!first.touches([weekly], since: first))
    }

    /// A read that found nothing changed leaves the change as it was; one that found anything at all
    /// is a new one, which search goes again for.
    @Test func everyReadThatFoundAChangeIsANewChange() {
        let start = MeetingsChange()
        #expect(start.next(told: [], tree: TreeChanges()) == start)
        var tree = TreeChanges()
        tree.paths = [weekly]
        let fromTree = start.next(told: [], tree: tree)
        #expect(fromTree.version == 1 && fromTree.paths == [weekly] && !fromTree.outline)
        let both = fromTree.next(told: ["\(nextWeek)/notes.md"], tree: tree)
        #expect(both.version == 2 && both.paths == [weekly, "\(nextWeek)/notes.md"])
        #expect(both.next(told: nil, tree: tree).paths == nil)
        #expect(both.next(told: nil, tree: tree).outline)
    }

    /// A brief is looked for again when one of the meetings it was read from changes, or when what
    /// chooses its meetings and folder does; not for a change elsewhere.
    @Test func aBriefIsTouchedByItsMeetingsOrTheOutline() {
        let start = MeetingsChange()
        #expect(told(["\(weekly)/summary.md"]).touchesBrief(read: [weekly, nextWeek], since: start))
        #expect(!told(["Other/2026-11-10 0900 Board/summary.md"]).touchesBrief(read: [weekly, nextWeek], since: start))
        var moved = TreeChanges()
        moved.paths = ["Other/2026-11-10 0900 Board"]
        moved.outline = true
        #expect(start.next(told: [], tree: moved).touchesBrief(read: [weekly], since: start))
        #expect(start.next(told: [], tree: moved).touchesBrief(read: [String](), since: start))
        #expect(told(nil).touchesBrief(read: [String](), since: start))
    }

    /// A meeting reached through a link, or with a file in it that's one, is told of where the file
    /// really is, which isn't its path: any change touches it. The temporary folder is itself reached
    /// through a link (/var is /private/var), as a Meetings folder can be: that doesn't count.
    @Test func aMeetingReachedThroughALinkIsTouchedByAnyChange() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("oatcake-told-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        for meeting in [weekly, nextWeek, "Archive/2026-10-05 1000 Weekly sync"] {
            try fm.createDirectory(at: root.appendingPathComponent(meeting), withIntermediateDirectories: true)
            try "The budget was agreed.\n".write(to: root.appendingPathComponent(meeting + "/summary.md"), atomically: true, encoding: .utf8)
        }
        try fm.createSymbolicLink(atPath: root.appendingPathComponent("Team/2026-10-05 1000 Weekly sync").path,
                                  withDestinationPath: "../Archive/2026-10-05 1000 Weekly sync")
        try fm.removeItem(at: root.appendingPathComponent(nextWeek + "/summary.md"))
        try fm.createSymbolicLink(atPath: root.appendingPathComponent(nextWeek + "/summary.md").path,
                                  withDestinationPath: "../../Archive/2026-10-05 1000 Weekly sync/summary.md")
        try fm.createSymbolicLink(atPath: root.appendingPathComponent("Linked team").path, withDestinationPath: "Team")
        let meetings = Meetings(root: root)
        #expect(meetings.toldAs(weekly) == weekly)
        #expect(meetings.toldAs("Archive/2026-10-05 1000 Weekly sync") == "Archive/2026-10-05 1000 Weekly sync")
        #expect(meetings.toldAs("Team/2026-10-05 1000 Weekly sync") == "")
        #expect(meetings.toldAs(nextWeek) == "")
        #expect(meetings.toldAs("Linked team/2026-11-09 1000 Weekly sync") == "")
        #expect(meetings.toldAs("Team/2026-11-23 1000 Weekly sync") == "")
        #expect(told(["Archive/2026-10-05 1000 Weekly sync/summary.md"]).touches([meetings.toldAs(nextWeek)], since: MeetingsChange()))
    }

    // MARK: What the tree shows changed

    private func meeting(_ path: String, title: String, series: String? = nil, day: Int) -> TreeNode {
        var node = TreeNode(name: (path as NSString).lastPathComponent, path: path, kind: .meeting)
        node.title = title
        node.series = series
        node.startedAt = gregorian.date(from: DateComponents(year: 2026, month: 11, day: day, hour: 10))
        node.participants = ["John Doe", "Jane Doe"]
        node.preview = "The budget was agreed."
        return node
    }

    /// A made-up library: a folder named like a weekly call, with its meetings, a meeting of a
    /// recurring series kept somewhere else, and a one-off at the top level.
    private func library() -> TreeNode {
        var team = TreeNode(name: "Team", path: "Team", kind: .folder)
        team.children = [meeting(nextWeek, title: "Weekly sync", series: "weekly@example.com", day: 16),
                         meeting(weekly, title: "Weekly sync", series: "weekly@example.com", day: 9)]
        var clients = TreeNode(name: "Clients", path: "Clients", kind: .folder)
        clients.children = [meeting("Clients/2026-11-12 1400 Supplier call", title: "Supplier call", series: "supplier@example.com", day: 12)]
        var root = TreeNode(name: "Meetings", path: "", kind: .folder)
        root.children = [clients, team, meeting("2026-11-10 0900 Coffee with Jane", title: "Coffee with Jane", day: 10)]
        return root
    }

    private func changing(_ path: String, in tree: TreeNode, _ change: (inout TreeNode) -> Void) -> TreeNode {
        var tree = tree
        func visit(_ node: inout TreeNode) {
            if node.path == path { return change(&node) }
            for i in node.children.indices { visit(&node.children[i]) }
        }
        visit(&tree)
        return tree
    }

    @Test func theTreeSaysWhichMeetingsAndFoldersChanged() throws {
        let before = library()
        #expect(treeChanges(from: nil, to: before) == nil)
        #expect(try #require(treeChanges(from: before, to: before)).paths.isEmpty)

        // A summary written: its first line, and the tags suggested with it.
        let summarised = changing(weekly, in: before) { $0.preview = "The pricing was agreed."; $0.tags = ["pricing"] }
        let summary = try #require(treeChanges(from: before, to: summarised))
        #expect(summary.paths == [weekly] && !summary.outline)

        let retitled = try #require(treeChanges(from: before, to: changing(weekly, in: before) { $0.title = "Weekly sync, moved" }))
        #expect(retitled.paths == [weekly] && retitled.outline)

        // A folder renamed: it and everything in it came and went, and the Meetings folder itself isn't said.
        let renamed = changing("Team", in: before) { team in
            team.name = "Team sync"
            team.path = "Team sync"
            for i in team.children.indices { team.children[i].path = "Team sync/" + team.children[i].name }
        }
        let rename = try #require(treeChanges(from: before, to: renamed))
        #expect(rename.paths == ["Team", weekly, nextWeek, "Team sync", "Team sync/2026-11-09 1000 Weekly sync", "Team sync/2026-11-16 1000 Weekly sync"])
        #expect(rename.outline)

        // A meeting added to a folder: the meeting, not the folder.
        let added = changing("Clients", in: before) { $0.children.append(meeting("Clients/2026-11-19 1400 Supplier call", title: "Supplier call", day: 19)) }
        let addition = try #require(treeChanges(from: before, to: added))
        #expect(addition.paths == ["Clients/2026-11-19 1400 Supplier call"] && addition.outline)
        #expect(try #require(treeChanges(from: added, to: before)) == addition)

        // The same meetings and folders in another order: what changed can't be said.
        var reordered = before
        reordered.children.reverse()
        #expect(treeChanges(from: before, to: reordered) == nil)
    }

    /**
     * What `outline` is for: when a change to the tree isn't one, a call's folder and earlier
     * meetings come out the same from the tree before and after it. Each of the tree's fields is
     * changed in turn, for calls with and without a series, named like a folder or a meeting.
     */
    @Test func aChangeOutsideTheOutlineLeavesEveryCallsMeetingsAsTheyWere() throws {
        let before = library()
        let calls: [(title: String, series: String?)] = [("Weekly sync", "weekly@example.com"), ("Weekly sync", nil), ("Team", nil),
                                                         ("Supplier call", "supplier@example.com"), ("Coffee with Jane", nil), ("Board", "board@example.com")]
        let date = gregorian.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 10))
        let changes: [(String, (inout TreeNode) -> Void)] = [
            ("preview", { $0.preview = "Nothing was agreed." }), ("tags", { $0.tags = ["renewal"] }),
            ("participants", { $0.participants = ["Richard Roe"] }), ("template", { $0.summaryTemplate = "Sales call" }),
            ("calendars", { $0.calendarIDs = [UUID()] }), ("end", { $0.endedAt = date }), ("granola", { $0.granola = true }),
            ("recording", { $0.recording = "2026-11-09-100000" }),
            ("title", { $0.title = "Board" }), ("series", { $0.series = "board@example.com" }), ("start", { $0.startedAt = date }),
            ("no series", { $0.series = nil }), ("no title", { $0.title = nil }),
        ]
        for path in [weekly, nextWeek, "Clients/2026-11-12 1400 Supplier call", "2026-11-10 0900 Coffee with Jane"] {
            for (field, change) in changes {
                let after = changing(path, in: before, change)
                // Already so (a one-off has no series to take away).
                guard after != before else { continue }
                let found = try #require(treeChanges(from: before, to: after))
                #expect(found.paths == [path], "\(field) of \(path)")
                guard !found.outline else { continue }
                for call in calls {
                    #expect(earlierMeetings(in: before, title: call.title, series: call.series).map(\.path)
                            == earlierMeetings(in: after, title: call.title, series: call.series).map(\.path), "\(field) of \(path), \(call)")
                    #expect(suggestedFolder(forCall: call.title, recurring: call.series != nil, series: call.series, in: before)
                            == suggestedFolder(forCall: call.title, recurring: call.series != nil, series: call.series, in: after), "\(field) of \(path), \(call)")
                }
                for folder in ["Team", "Clients", ""] {
                    #expect(earlierMeetings(in: before, folder: folder).map(\.path) == earlierMeetings(in: after, folder: folder).map(\.path))
                }
            }
        }
        // The fields that choose them do count.
        for (field, change) in changes.suffix(5) {
            #expect(try #require(treeChanges(from: before, to: changing(weekly, in: before, change))).outline, "\(field)")
        }
    }
}
