// A call's folder as Record a call's folder picker has it, shared with Home: Home keeps a call's brief
// with the folder Record a call would open on, so a brief written in one is the call's in the other.

import OatcakeCore

/// A suggested folder as the picker has it (its choices that aren't a folder's path, topLevel and
/// newFolder, are the core's: CallFolderChoice.swift).
func pickerValue(_ folder: CallFolder) -> String {
    switch folder {
    case .topLevel: topLevel
    case .existing(let path): path
    case .new: newFolder
    }
}

/// The folder Record a call opens on for a call, given the brief kept for it (the core's folderTaken).
func folderTaken(suggested: String, brief: CallBrief?, tree: TreeNode?) -> String {
    folderTaken(suggested: suggested, brief: brief.map { (folder: $0.folder, suggested: $0.suggested) }, tree: tree)
}

/// A call's earlier meetings (their paths, newest first). A calendar call's are its series',
/// whichever folder it goes in. A call with no event has only the folder chosen for it, as the
/// picker has it, to go by (see earlierMeetings).
func earlierMeetingPaths(in tree: TreeNode, folder: String, event: CalendarEvent?) -> [String] {
    guard let event else { return earlierMeetings(in: tree, folder: folder == newFolder || folder == topLevel ? "" : folder).map(\.path) }
    return earlierMeetings(in: tree, title: event.title, series: event.seriesId).map(\.path)
}
