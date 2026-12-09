import CoreServices
import Foundation

/**
 * Calls back on the main queue (debounced) whenever anything under a folder changes, with what
 * changed. A change only to hidden files isn't told: an atomic write's temporary file (Oatcake and
 * its MCP server write `.name.UUID.tmp` and rename it into place, and the rename is told), Finder's
 * `.DS_Store`. Nothing Oatcake reads from the Meetings folder is hidden.
 */
public final class FolderWatcher {
    private var stream: FSEventStreamRef?
    private let onChange: (_ changed: Set<String>?) -> Void
    /// The folder, by its path as macOS gives it: /var/folders is /private/var/folders, say.
    private let root: String
    /// The one file whose changes are told, by its path as macOS gives it, or nil for every file.
    private let only: String?

    /// With `only`, a file's name, only a change to that file in the folder is told: Record a call's
    /// prep notes, in a data folder where a model downloading or a recording under way writes all the time.
    /// `onChange` is given the paths of what changed, relative to the folder ("" is the folder itself),
    /// or nil when anything may have (changed).
    public init(_ url: URL, only file: String? = nil, onChange: @escaping (_ changed: Set<String>?) -> Void) {
        self.onChange = onChange
        // macOS names a file by its real path, with each name as it's written on the disk.
        root = realpath(url.path, nil).map { real in
            defer { free(real) }
            return String(cString: real)
        } ?? url.standardizedFileURL.path
        only = file.map { [root] in root + "/" + $0 }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            let paths = paths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
            var told = false
            var changed: Set<String>? = []
            for i in 0..<count {
                let path = String(cString: paths[i])
                guard FolderWatcher.tells(path, flags[i], only: watcher.only) else { continue }
                told = true
                changed = changed.flatMap { changed in FolderWatcher.changed(path, flags[i], in: watcher.root).map { changed.union([$0]) } }
            }
            if told { watcher.onChange(changed) }
        }
        // WatchRoot: the folder itself being moved, renamed or deleted, or made again, is heard too.
        // FileEvents: each change names its file, not only the folder it's in.
        stream = FSEventStreamCreate(nil, callback, &context, [url.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.25,
                                     FSEventStreamCreateFlags(kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagFileEvents))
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

    deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }
}
