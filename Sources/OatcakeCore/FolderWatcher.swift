import CoreServices
import Foundation

/// A folder renamed or moved within a watched folder, as macOS told of it: what was at `from` is at
/// `to` now, each by its path in the watched folder.
public struct Renamed: Equatable, Sendable {
    public var from: String
    public var to: String

    public init(from: String, to: String) {
        self.from = from
        self.to = to
    }
}

/**
 * Calls back on the main queue (debounced) whenever anything under a folder changes, with what
 * changed. A change only to hidden files isn't told: an atomic write's temporary file (Oatcake and
 * its MCP server write `.name.UUID.tmp` and rename it into place, and the rename is told), Finder's
 * `.DS_Store`. Nothing Oatcake reads from the Meetings folder is hidden.
 */
public final class FolderWatcher {
    private var stream: FSEventStreamRef?
    private let onChange: (_ changed: Set<String>?) -> Void
    private let onRename: ((_ renamed: [Renamed]) -> Void)?
    /// The folder, by its path as macOS gives it: /var/folders is /private/var/folders, say.
    private let root: String
    /// The one file whose changes are told, by its path as macOS gives it, or nil for every file.
    private let only: String?

    /// With `only`, a file's name, only a change to that file in the folder is told: Record a call's
    /// prep notes, in a data folder where a model downloading or a recording under way writes all the time.
    /// `onChange` is given the paths of what changed, relative to the folder ("" is the folder itself),
    /// or nil when anything may have (changed). `renamed`, when it's given, is told first of the
    /// folders in it that were renamed or moved within it, and where they went.
    public init(_ url: URL, only file: String? = nil, renamed onRename: ((_ renamed: [Renamed]) -> Void)? = nil,
                onChange: @escaping (_ changed: Set<String>?) -> Void) {
        self.onChange = onChange
        self.onRename = onRename
        // macOS names a file by its real path, with each name as it's written on the disk.
        root = realpath(url.path, nil).map { real in
            defer { free(real) }
            return String(cString: real)
        } ?? url.standardizedFileURL.path
        only = file.map { [root] in root + "/" + $0 }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, data, flags, _ in
            guard let info else { return }
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            // A dictionary for each change (UseExtendedData), with its path and its file's ID. Swift doesn't
            // see their keys' names (kFSEventStreamEventExtendedDataPathKey, …ExtendedFileIDKey).
            let list = unsafeBitCast(data, to: NSArray.self)
            let events = (0..<count).map { i in
                let event = list[i] as? NSDictionary
                return Event(path: event?["path"] as? String ?? "", flags: flags[i], fileID: (event?["fileID"] as? NSNumber)?.uint64Value)
            }
            var told = false
            var changed: Set<String>? = []
            for event in events {
                guard FolderWatcher.tells(event.path, event.flags, only: watcher.only) else { continue }
                told = true
                changed = changed.flatMap { changed in FolderWatcher.changed(event.path, event.flags, in: watcher.root).map { changed.union([$0]) } }
            }
            if let onRename = watcher.onRename {
                let renamed = FolderWatcher.renamed(events, in: watcher.root)
                if !renamed.isEmpty { onRename(renamed) }
            }
            if told { watcher.onChange(changed) }
        }
        // WatchRoot: the folder itself being moved, renamed or deleted, or made again, is heard too.
        // FileEvents: each change names its file, not only the folder it's in. UseExtendedData (which
        // needs UseCFTypes): each change carries its file's ID, which pairs a rename's two halves.
        let flags = kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagFileEvents
            | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagUseExtendedData
        stream = FSEventStreamCreate(nil, callback, &context, [url.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.25,
                                     FSEventStreamCreateFlags(flags))
        if let stream {
            FSEventStreamSetDispatchQueue(stream, .main)
            FSEventStreamStart(stream)
        }
    }

    /// Changes macOS couldn't name one by one (too many, or a drive came or went), or the folder
    /// itself moved or was made again: anything may have changed.
    private static let anything = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped
        | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagEventIdsWrapped | kFSEventStreamEventFlagRootChanged
        | kFSEventStreamEventFlagMount | kFSEventStreamEventFlagUnmount)

    /// Whether a change macOS reports, to the file at `path`, is told.
    static func tells(_ path: String, _ flags: FSEventStreamEventFlags, only: String? = nil) -> Bool {
        if flags & anything != 0 { return true }
        if let only { return path == only }
        return !(path as NSString).lastPathComponent.hasPrefix(".")
    }

    /// What a change macOS reports, to the file at `path`, says changed in the folder at `root` (its
    /// path as macOS gives it): that file, by its path in the folder, or nil when anything may have,
    /// as when the change is somewhere macOS doesn't name by a path in the folder.
    static func changed(_ path: String, _ flags: FSEventStreamEventFlags, in root: String) -> String? {
        if flags & anything != 0 { return nil }
        // A folder can be named with a slash at its end.
        let path = path.hasSuffix("/") ? String(path.dropLast()) : path
        if path == root { return "" }
        guard path.hasPrefix(root + "/") else { return nil }
        return String(path.dropFirst(root.count + 1))
    }

    /// A change macOS reports: to the file at `path`, what happened to it, and the file's ID.
    struct Event {
        var path: String
        var flags: FSEventStreamEventFlags
        var fileID: UInt64?
    }

    /**
     * The folders that `events` (as macOS reports them, in order) say were renamed or moved within the
     * folder at `root` (its path as macOS gives it), and where to. macOS tells of each twice, one change
     * after the other with the same file ID: where it was, then where it is. One moved in from outside
     * or out of the folder is told once, so it isn't here; neither is a file renamed (an atomic write
     * putting its temporary file in place).
     */
    static func renamed(_ events: [Event], in root: String) -> [Renamed] {
        let folderRenamed = FSEventStreamEventFlags(kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagItemIsDir)
        var renamed: [Renamed] = []
        var i = 0
        while i + 1 < events.count {
            let (was, now) = (events[i], events[i + 1])
            if was.flags & folderRenamed == folderRenamed, now.flags & folderRenamed == folderRenamed,
               let id = was.fileID, id == now.fileID,
               let from = changed(was.path, was.flags, in: root), let to = changed(now.path, now.flags, in: root),
               !from.isEmpty, !to.isEmpty, from != to {
                renamed.append(Renamed(from: from, to: to))
                i += 2
            } else {
                i += 1
            }
        }
        return renamed
    }

    deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }
}
