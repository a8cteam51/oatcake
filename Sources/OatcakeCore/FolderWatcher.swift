import CoreServices
import Foundation

/**
 * Calls back on the main queue (debounced) whenever anything under a folder changes. A change only
 * to hidden files isn't told: an atomic write's temporary file (Oatcake and its MCP server write
 * `.name.UUID.tmp` and rename it into place, and the rename is told), Finder's `.DS_Store`. Nothing
 * Oatcake reads from the Meetings folder is hidden.
 */
public final class FolderWatcher {
    private var stream: FSEventStreamRef?
    private let onChange: () -> Void
    /// The one file whose changes are told, by its path as macOS gives it, or nil for every file.
    private let only: String?

    /// With `only`, a file's name, only a change to that file in the folder is told: Record a call's
    /// prep notes, in a data folder where a model downloading or a recording under way writes all the time.
    public init(_ url: URL, only file: String? = nil, onChange: @escaping () -> Void) {
        self.onChange = onChange
        // macOS names a file by its real path: /var/folders is /private/var/folders, say.
        only = file.map { name in
            guard let real = realpath(url.path, nil) else { return url.appendingPathComponent(name).path }
            defer { free(real) }
            return String(cString: real) + "/" + name
        }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            let paths = paths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
            if (0..<count).contains(where: { FolderWatcher.tells(String(cString: paths[$0]), flags[$0], only: watcher.only) }) {
                watcher.onChange()
            }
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

    /// Whether a change macOS reports, to the file at `path`, is told.
    static func tells(_ path: String, _ flags: FSEventStreamEventFlags, only: String? = nil) -> Bool {
        // Changes macOS couldn't name one by one (too many, or a drive came or went), or the folder
        // itself moved or was made again: anything may have changed.
        let anything = kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped
            | kFSEventStreamEventFlagEventIdsWrapped | kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagMount | kFSEventStreamEventFlagUnmount
        if flags & FSEventStreamEventFlags(anything) != 0 { return true }
        if let only { return path == only }
        return !(path as NSString).lastPathComponent.hasPrefix(".")
    }

    deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }
}
