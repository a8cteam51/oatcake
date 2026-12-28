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
