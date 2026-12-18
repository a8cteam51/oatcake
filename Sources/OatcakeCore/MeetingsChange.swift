// What changed in the Meetings folder from one read of it to the next, so that what's shown from some
// meetings' files is read again when a change touches them, rather than whenever anything in the
// folder changes: the open meeting, and a call's brief on Home and Record a call. Search, which reads
// every meeting, goes again for any change.

import Foundation

/**
 * What a read of the Meetings folder found had changed since the read before, by path in the
 * Meetings folder: the files, meetings and folders macOS told of (FolderWatcher), and the meetings
 * and folders the tree shows came, went or changed (treeChanges).
 */
public struct MeetingsChange: Equatable, Sendable {
    /// Counts the reads that found a change.
    public private(set) var version = 0
    /// What changed, by path; nil when anything may have: macOS couldn't name the changes, a drive
    /// came or went, the folder went or came back, or another was chosen.
    public private(set) var paths: Set<String>? = []
    /// What a call's folder and earlier meetings are chosen by changed (TreeChanges.outline). True
    /// when anything may have.
    public private(set) var outline = false

    public init() {}

    /**
     * The change a read found, after this one: what macOS told of since the read before (`told`),
     * and what the tree shows changed (`tree`, nil when there was no tree before). nil in either is
     * anything. A read that found nothing changed gives this change back.
     */
    public func next(told: Set<String>?, tree: TreeChanges?) -> MeetingsChange {
        let paths = told.flatMap { told in tree.map { told.union($0.paths) } }
        guard paths?.isEmpty != true else { return self }
        var next = MeetingsChange()
        next.version = version + 1
        next.paths = paths
        next.outline = paths == nil || tree?.outline == true
        return next
    }

    /**
     * Whether what was read from the meetings or folders at `shown` (their paths) when the change was
     * `old` may be different now: one of them, something in one, or a folder one is in changed. So may
     * anything when a read came in between that wasn't seen (this isn't the change after `old`), or
     * when macOS couldn't say what changed.
     */
    public func touches(_ shown: some Sequence<String>, since old: MeetingsChange) -> Bool {
        guard version != old.version else { return false }
        guard version == old.version + 1, let paths else { return true }
        // Without regard to case, as the Mac's disks name files: a name told in another case than
        // the one shown is the same file there.
        let changed = paths.map { $0.lowercased() }
        return shown.contains { shown in
            let shown = shown.lowercased()
            return changed.contains { isIn($0, shown) || isIn(shown, $0) }
        }
    }

    /**
     * Whether a call's brief, as it was looked for when the change was `old`, may be different now:
     * which of the earlier meetings at `read` have a summary (touches), or which meetings are its
     * earlier ones and which folder it goes in (the outline).
     */
    public func touchesBrief(read: some Sequence<String>, since old: MeetingsChange) -> Bool {
        (version != old.version && outline) || touches(read, since: old)
    }
}

/// The meetings briefSources reads from, of a call's `earlier` ones and the others in its category
/// (`inCategory`), each newest first, for a brief found from them to be looked for again when one
/// changes (touchesBrief).
public func briefReads(_ earlier: [String], inCategory: [String] = []) -> [String] {
    Array(earlier.prefix(briefLooksBack)) + inCategory.prefix(briefLooksBack)
}

/// Whether `path` is `folder` or something in it. Everything is in the Meetings folder itself ("").
func isIn(_ path: String, _ folder: String) -> Bool {
    folder.isEmpty || path == folder || path.hasPrefix(folder + "/")
}

/// What changed from one tree of the Meetings folder to the next, as the trees show it (treeChanges).
public struct TreeChanges: Equatable, Sendable {
    /// The meetings and folders that came or went (a rename is both), and the meetings whose
    /// meeting.json or summary reads differently. A folder is here when it comes or goes, not when
    /// something in it changes.
    public var paths: Set<String> = []
    /// What a call's folder and earlier meetings are chosen by (suggestedFolder, earlierMeetings),
    /// and its category and that category's other meetings (suggestedCategory, categoryMeetings),
    /// changed: a meeting or folder came, went or was renamed, or a meeting's title, series, date or
    /// category changed.
    public var outline = false

    public init() {}
}

/// What changed from the tree `old` to `new`; nil when anything may have: there was no tree before,
/// or the two differ in a way no meeting or folder does (the order they're in).
public func treeChanges(from old: TreeNode?, to new: TreeNode) -> TreeChanges? {
    guard let old else { return nil }
    let before = nodesByPath(old), after = nodesByPath(new)
    var changes = TreeChanges()
    for (path, node) in after where before[path] != node {
        changes.paths.insert(path)
        if before[path].map(outlined) != outlined(node) { changes.outline = true }
    }
    for path in before.keys where after[path] == nil {
        changes.paths.insert(path)
        changes.outline = true
    }
    if changes.paths.isEmpty && old != new { return nil }
    return changes
}

/// Every meeting and folder in `tree`, by its path, each without what's in it.
private func nodesByPath(_ tree: TreeNode) -> [String: TreeNode] {
    var nodes: [String: TreeNode] = [:]
    func add(_ node: TreeNode) {
        for child in node.children {
            var alone = child
            alone.children = []
            nodes[child.path] = alone
            add(child)
        }
    }
    add(tree)
    return nodes
}

/// A meeting as a call's folder and earlier meetings are chosen by, and by its category the other
/// meetings its brief reads. What's left out (who was in it,
/// its tags, template, calendars, end, where it came from, and its summary's first line) isn't what
/// they're chosen by. Anything not left out counts, so something the tree comes to hold later counts
/// until it's known not to.
private func outlined(_ node: TreeNode) -> TreeNode {
    var node = node
    node.participants = []
    node.tags = []
    node.summaryTemplate = nil
    node.calendarIDs = nil
    node.endedAt = nil
    node.granola = false
    node.recording = nil
    node.preview = ""
    return node
}

extension Meetings {
    /**
     * The path in the Meetings folder that a change to the meeting at `rel` is told by (MeetingsChange):
     * its own, or "" (the Meetings folder, which every change touches) when it's reached through a
     * link, or a file in it is one. macOS tells of a change where the file really is, and a link that
     * leads somewhere else in the Meetings folder is followed (resolveInside, fileInside).
     */
    public func toldAs(_ rel: String) -> String {
        let dir = root.appendingPathComponent(rel)
        guard let realRoot = realPath(root.path), let real = realPath(dir.path),
              real == (rel.isEmpty ? realRoot : realRoot + "/" + rel) else { return "" }
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isSymbolicLinkKey], options: [.skipsHiddenFiles])) ?? []
        let linked = files.contains { (try? $0.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != false }
        return linked ? "" : rel
    }
}

/// The path with every link in it followed, and each name as the disk has it; nil when it isn't there.
private func realPath(_ path: String) -> String? {
    realpath(path, nil).map { real in
        defer { free(real) }
        return String(cString: real)
    }
}
