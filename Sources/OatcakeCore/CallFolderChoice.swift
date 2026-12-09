// The folder Record a call opens on, as its folder picker has it. Home keeps a call's brief with the
// same folder, so a brief written in one is the call's in the other.

import Foundation

/// The folder picker's two choices that aren't a folder's path.
public let topLevel = "\u{0}top"
public let newFolder = "\u{0}new"

/**
 * The folder Record a call opens on for a call: the one it suggests, unless the brief kept for the
 * call (`brief`: the folder it was written for, and the one suggested then) was written for
 * another, chosen by hand (see folderForRecording). The picker's Top level and New folder are
 * always there to go back to; a path is while the library has a folder at it.
 */
public func folderTaken(suggested: String, brief: (folder: String, suggested: String)?, tree: TreeNode?) -> String {
    folderForRecording(suggested: suggested, brief: brief) {
        $0 == topLevel || $0 == newFolder || tree?.find($0)?.kind == .folder
    }
}
