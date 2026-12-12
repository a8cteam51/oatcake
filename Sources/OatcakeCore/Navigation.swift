// Where you are among the meetings: following a folder or meeting that has moved, falling back when
// one has gone, the row that's next after some go to the Trash, and Back and Forward.

import Foundation

/// `path` after the folder or meeting at `from` has moved to `to`: it, or anything inside it,
/// follows; anything else (a sibling whose name only starts the same, say) stays where it is.
public func remapped(_ path: String, from: String, to: String) -> String {
    path == from ? to : path.hasPrefix(from + "/") ? to + path.dropFirst(from.count) : path
}

/**
 * Of the renames and moves macOS told of (FolderWatcher, in the order it told them), those that what
 * Oatcake keeps by path follows, as it follows one made in Oatcake: each whose old place `tree` (as
 * read since) no longer has, and that took a meeting or folder somewhere `tree` has one, after any
 * rename told later took it on. `before`, the tree as it was shown, says which it was: a meeting
 * that's a folder where it went, or the other way round, isn't followed. One that isn't in `before`
 * (a meeting just saved) is.
 * One made in Oatcake is told too, once Oatcake has followed it: nothing is kept at its old place, so
 * following it again changes nothing, and once something else has that place it isn't followed.
 * Nor is one from a name starting with ".", where an import makes a meeting before it's put in place.
 * One that went on somewhere macOS didn't say (out of the Meetings folder, say) isn't followed, and
 * what's kept for it stays where it was, as for one deleted.
 */
public func renamesToFollow(_ renamed: [Renamed], to tree: TreeNode, from before: TreeNode?) -> [Renamed] {
    renamed.indices.compactMap { i in
        let rename = renamed[i]
        guard !rename.from.split(separator: "/").contains(where: { $0.hasPrefix(".") }), tree.find(rename.from) == nil else { return nil }
        let end = renamed[(i + 1)...].reduce(rename.to) { remapped($0, from: $1.from, to: $1.to) }
        guard let now = tree.find(end), before?.find(rename.from).map({ $0.kind == now.kind }) ?? true else { return nil }
        return rename
    }
}

/// The folder at `path` if the tree still has it, or else the nearest folder above it that it has
/// ("", the Meetings folder itself, at worst).
public func nearestFolder(_ path: String, in tree: TreeNode) -> String {
    var path = path
    while !path.isEmpty, tree.find(path)?.kind != .folder { path = (path as NSString).deletingLastPathComponent }
    return path
}

/// The row to show once `removed` have left `list`, as Mail chooses after a delete: the first row
/// after the last one removed, or else the nearest before it. nil when nothing is left, or when
/// none of `removed` was in the list.
public func rowAfterRemoving(_ removed: Set<String>, from list: [String]) -> String? {
    guard let last = list.lastIndex(where: removed.contains) else { return nil }
    return list[(last + 1)...].first { !removed.contains($0) } ?? list[..<last].last { !removed.contains($0) }
}

/// Back and Forward through the places a link took you from, as a browser keeps them. A place that
/// has gone since (a meeting moved to the Trash) is skipped over.
public struct History<Place: Equatable> {
    private var back: [Place] = []
    private var forward: [Place] = []

    public init() {}

    /// Leaving `current` by following a link: it can be gone back to, and what was ahead is dropped.
    public mutating func leave(_ current: Place) {
        if back.last != current { back.append(current) }
        forward = []
    }

    /// Where Back goes from `current`: the latest place left that `exists` still, or nil.
    public mutating func goBack(from current: Place, where exists: (Place) -> Bool) -> Place? {
        while let place = back.popLast() {
            guard place != current, exists(place) else { continue }
            forward.append(current)
            return place
        }
        return nil
    }

    /// Where Forward goes from `current`, after going back: the place gone back from, or nil.
    public mutating func goForward(from current: Place, where exists: (Place) -> Bool) -> Place? {
        while let place = forward.popLast() {
            guard place != current, exists(place) else { continue }
            back.append(current)
            return place
        }
        return nil
    }

    public func canGoBack(from current: Place, where exists: (Place) -> Bool) -> Bool { back.contains { $0 != current && exists($0) } }
    public func canGoForward(from current: Place, where exists: (Place) -> Bool) -> Bool { forward.contains { $0 != current && exists($0) } }
}
