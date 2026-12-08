// A folder as its page sums it up: when its meetings were, who was in them and what's still open
// from them. Made from the tree and the to-dos as they were last read, so nothing is read from disk
// for it, and nothing is stored: it's all in each meeting's meeting.json and todo.md already.

import Foundation

/// Whether the meeting at `path` is in `folder` or in a folder inside it, as Ask's folder choice
/// takes them in. "" is the Meetings folder itself, which has every meeting but not your own list.
public func isInFolder(_ path: String, _ folder: String) -> Bool {
    folder.isEmpty ? !path.isEmpty : path.hasPrefix(folder + "/")
}

/// What a folder's page shows.
public struct FolderPage: Equatable, Sendable {
    /// How many meetings it has, the folders inside it included, and how many of those are in the
    /// folders inside it: the sidebar and the meeting list count only a folder's own.
    public var meetings = 0
    public var inFoldersInside = 0
    /// When the first and the last of them happened (meetingDate). nil when none has a date.
    public var first: Date?
    public var last: Date?
    /// Who was in them, the most meetings first and A–Z among equals, without you; each name as the
    /// newest meeting with them writes it, without what's in brackets after it.
    public var people: [PersonCount] = []
    /// The open to-dos from them, each with its meeting, earliest due first.
    public var open: [TodoItem] = []

    /// No meetings in it or in the folders inside it.
    public var isEmpty: Bool { meetings == 0 }
}

/**
 * A folder's page, from the tree as it was last read and every to-do (`items`). It counts the
 * meetings in the folders inside it too: a client's folder with Kick-off and Weekly inside it is
 * one client. With `todos` false (to-dos turned off in Settings), no to-dos. A folder that isn't in
 * the tree has an empty page.
 */
public func folderPage(_ path: String, in tree: TreeNode?, items: [TodoItem], myName: String, todos: Bool = true) -> FolderPage {
    guard let folder = tree?.find(path), folder.kind == .folder else { return FolderPage() }
    let meetings = folder.allMeetings
    let dates = meetings.compactMap(meetingDate)
    // Newest first, so a name is written as the newest meeting with them writes it.
    let people = peopleByMeetings(meetings.sorted(by: newestFirst), besides: myName)
    return FolderPage(meetings: meetings.count, inFoldersInside: meetings.count - folder.meetings.count,
                      first: dates.min(), last: dates.max(),
                      people: people.map { PersonCount(name: plainName($0.name), meetings: $0.meetings) },
                      open: todos ? items.filter { !$0.todo.done && isInFolder($0.meeting.path, path) }.sorted(by: dueFirst) : [])
}
