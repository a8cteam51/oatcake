import CoreServices
import Foundation
import Testing
@testable import OatcakeCore

/// The folder watcher, with what macOS itself reports (FSEvents), in a folder made for each test.
@MainActor struct FolderWatcherTests {
    /// How many times the watcher has told of a change, and what it said changed since `count` was last set to 0.
    private final class Told {
        var count = 0 { didSet { if count == 0 { changed = [] } } }
        var changed: Set<String>? = []

        func tell(_ paths: Set<String>?) {
            count += 1
            changed = changed.flatMap { changed in paths.map { changed.union($0) } }
        }
    }

    /// A folder with a meeting in it, settled: what made it isn't reported to a watcher started after
    /// (macOS reports a change a few milliseconds after it, or at most a quarter of a second, on a busy Mac later).
    private func folder() async throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-watch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Team/2026-11-09 1000 Weekly sync"), withIntermediateDirectories: true)
        try "{}".write(to: dir.appendingPathComponent("Team/2026-11-09 1000 Weekly sync/meeting.json"), atomically: false, encoding: .utf8)
        try await Task.sleep(for: .seconds(1))
        return dir
    }

    /**
     * Whether the watcher tells of a change made by `change`, waiting up to two seconds for it: well
     * past the quarter of a second it gathers changes for, and the few milliseconds macOS takes. With
     * `untold`, changes that mustn't be told are made first, and `change` a little after them: macOS
     * tells of changes in the order they're made, so once `change` is told, they would have been
     * told too, before it or with it, and what's told says whether they were. That's in place of
     * waiting two seconds to be told of nothing.
     */
    private func tells(_ told: Told, after untold: (() throws -> Void)? = nil, _ change: () throws -> Void) async throws -> Bool {
        try await Task.sleep(for: .milliseconds(300))
        told.count = 0
        if let untold {
            try untold()
            // Longer than the watcher gathers changes for, so they'd be told on their own, first.
            try await Task.sleep(for: .milliseconds(300))
        }
        try change()
        for _ in 0..<100 where told.count == 0 { try await Task.sleep(for: .milliseconds(20)) }
        return told.count > 0
    }

    private func inPlace(_ file: URL, _ text: String) throws {
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    }

    /// A change to a file is told, however it's made, by its path in the folder; one only to hidden
    /// files (an atomic write's temporary file left behind, Finder's .DS_Store) isn't.
    @Test func hiddenFilesAloneAreNotTold() async throws {
        let dir = try await folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let meeting = dir.appendingPathComponent("Team/2026-11-09 1000 Weekly sync")
        let told = Told()
        let watcher = FolderWatcher(dir) { told.tell($0) }
        let summary = meeting.appendingPathComponent("summary.md")
        // The temporary folder is reached through a link (/var is /private/var), as macOS doesn't name it.
        let inFolder = "Team/2026-11-09 1000 Weekly sync/summary.md"
        let hiddenAlone = {
            try Data([0]).write(to: dir.appendingPathComponent(".DS_Store"))
            try Data([0]).write(to: meeting.appendingPathComponent(".DS_Store"))
            let temporary = meeting.appendingPathComponent(".summary.md.\(UUID().uuidString).tmp")
            try "Left behind".write(to: temporary, atomically: false, encoding: .utf8)
            try FileManager.default.removeItem(at: temporary)
        }
        // The hidden files weren't told: the first thing told is the summary, and nothing hidden is.
        #expect(try await tells(told, after: hiddenAlone) { try writeAtomic(summary, "The budget was agreed.\n") })
        #expect(told.changed?.contains(inFolder) == true && told.changed?.contains { $0.hasPrefix(".") || $0.contains("/.") } == false)
        #expect(try await tells(told) { try inPlace(summary, "The pricing was agreed.\n") })
        #expect(told.changed?.contains(inFolder) == true)
        #expect(try await tells(told) { try FileManager.default.removeItem(at: summary) })
        #expect(told.changed?.contains(inFolder) == true)
        #expect(try await tells(told) {
            try FileManager.default.moveItem(at: meeting, to: dir.appendingPathComponent("Team/2026-11-10 1000 Weekly sync"))
        })
        // Its old name and its new one, which macOS may tell of one after the other.
        let both: Set<String> = ["Team/2026-11-09 1000 Weekly sync", "Team/2026-11-10 1000 Weekly sync"]
        for _ in 0..<100 where told.changed?.isSuperset(of: both) == false { try await Task.sleep(for: .milliseconds(20)) }
        #expect(told.changed?.isSuperset(of: both) == true)
        _ = watcher
    }

    /// With one file named, a change to it is told, and none to anything else in the folder or in
    /// the folders inside it.
    @Test func onlyThatFileIsTold() async throws {
        let dir = try await folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let models = dir.appendingPathComponent("models"), prep = dir.appendingPathComponent("prep.json")
        try FileManager.default.createDirectory(at: models, withIntermediateDirectories: true)
        let told = Told()
        // The temporary folder is reached through a link (/var is /private/var), as macOS doesn't name it.
        let watcher = FolderWatcher(dir, only: "prep.json") { told.tell($0) }
        let others = {
            try Data(count: 1 << 16).write(to: models.appendingPathComponent("model.gguf.part"))
            try writeAtomic(dir.appendingPathComponent("calendars.json"), "[]")
            try Data([0]).write(to: dir.appendingPathComponent("prep.json.bak"))
        }
        // The other files weren't told: prep.json is, and alone.
        #expect(try await tells(told, after: others) { try writeAtomic(prep, "{}") })
        #expect(told.changed == ["prep.json"])
        #expect(try await tells(told) { try inPlace(prep, #"{"a":"b"}"#) })
        #expect(try await tells(told) { try FileManager.default.removeItem(at: prep) })
        _ = watcher
    }

    /// A folder renamed or moved within the folder is told with where it went, once; one moved out of
    /// it isn't, as there's nowhere in it to say.
    @Test func aFolderRenamedWithinIsToldWithWhereItWent() async throws {
        let dir = try await folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let told = Told()
        let renamed = Locked<[Renamed]>([])
        let watcher = FolderWatcher(dir, renamed: { renamed.value += $0 }) { told.tell($0) }
        let fm = FileManager.default
        #expect(try await tells(told) {
            try fm.moveItem(at: dir.appendingPathComponent("Team/2026-11-09 1000 Weekly sync"), to: dir.appendingPathComponent("Team/2026-11-10 1000 Weekly sync"))
        })
        #expect(renamed.value == [Renamed(from: "Team/2026-11-09 1000 Weekly sync", to: "Team/2026-11-10 1000 Weekly sync")])
        renamed.value = []
        #expect(try await tells(told) { try fm.moveItem(at: dir.appendingPathComponent("Team"), to: dir.appendingPathComponent("Clients")) })
        #expect(renamed.value == [Renamed(from: "Team", to: "Clients")])
        renamed.value = []
        let outside = dir.deletingLastPathComponent().appendingPathComponent("oatcake-watch-out-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: outside) }
        #expect(try await tells(told) { try fm.moveItem(at: dir.appendingPathComponent("Clients"), to: outside) })
        #expect(renamed.value.isEmpty)
        _ = watcher
    }

    /// A rename's two halves are told one after the other with the same file ID: only those pair up.
    @Test func renamesArePairedByTheirFileID() {
        let folder = FSEventStreamEventFlags(kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagItemIsDir)
        let file = FSEventStreamEventFlags(kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagItemIsFile)
        func event(_ path: String, _ flags: FSEventStreamEventFlags = folder, id: UInt64? = 7) -> FolderWatcher.Event {
            FolderWatcher.Event(path: path, flags: flags, fileID: id)
        }
        #expect(FolderWatcher.renamed([event("/Meetings/Team"), event("/Meetings/Clients")], in: "/Meetings") == [Renamed(from: "Team", to: "Clients")])
        // Two folders, each moved in or out of the folder once, one after the other.
        #expect(FolderWatcher.renamed([event("/Meetings/Team", id: 7), event("/Meetings/Clients", id: 8)], in: "/Meetings").isEmpty)
        #expect(FolderWatcher.renamed([event("/Meetings/Team", id: nil), event("/Meetings/Clients", id: nil)], in: "/Meetings").isEmpty)
        // An atomic write's temporary file put in place is a file renamed, not a folder.
        #expect(FolderWatcher.renamed([event("/Meetings/Team/.summary.md.1.tmp", file), event("/Meetings/Team/summary.md", file)], in: "/Meetings").isEmpty)
        // Out of the folder, or the folder itself.
        #expect(FolderWatcher.renamed([event("/Meetings/Team"), event("/Other/Team")], in: "/Meetings").isEmpty)
        #expect(FolderWatcher.renamed([event("/Meetings"), event("/Meetings 2")], in: "/Meetings").isEmpty)
        // A folder renamed twice: each in turn, with whatever else was told around them.
        let modified = FSEventStreamEventFlags(kFSEventStreamEventFlagItemModified)
        #expect(FolderWatcher.renamed([event("/Meetings/Team/summary.md", modified), event("/Meetings/A"), event("/Meetings/B"),
                                       event("/Meetings/B"), event("/Meetings/C"), event("/Meetings/C/summary.md", modified)], in: "/Meetings")
                == [Renamed(from: "A", to: "B"), Renamed(from: "B", to: "C")])
    }

    /// What macOS can't name one change at a time, or the folder itself moving, is always told.
    @Test func whatCantBeNamedIsTold() {
        let flags = [kFSEventStreamEventFlagMustScanSubDirs, kFSEventStreamEventFlagUserDropped, kFSEventStreamEventFlagKernelDropped,
                     kFSEventStreamEventFlagEventIdsWrapped, kFSEventStreamEventFlagRootChanged, kFSEventStreamEventFlagMount, kFSEventStreamEventFlagUnmount]
        for flag in flags.map(FSEventStreamEventFlags.init) {
            #expect(FolderWatcher.tells("/Meetings/.hidden", flag))
            #expect(FolderWatcher.tells("/Data", flag, only: "/Data/prep.json"))
        }
        let changed = FSEventStreamEventFlags(kFSEventStreamEventFlagItemModified)
        #expect(FolderWatcher.tells("/Meetings/Team/summary.md", changed))
        #expect(!FolderWatcher.tells("/Meetings/Team/.summary.md.tmp", changed))
        #expect(FolderWatcher.tells("/Data/prep.json", changed, only: "/Data/prep.json"))
        #expect(!FolderWatcher.tells("/Data/Models/prep.json", changed, only: "/Data/prep.json"))
    }

    /// What's told is said by its path in the folder; anything may have changed when it's somewhere
    /// else, or when macOS can't name what changed.
    @Test func whatChangedIsSaidByItsPathInTheFolder() {
        let changed = FSEventStreamEventFlags(kFSEventStreamEventFlagItemModified)
        #expect(FolderWatcher.changed("/Meetings/Team/2026-11-09 1000 Weekly sync/summary.md", changed, in: "/Meetings")
                == "Team/2026-11-09 1000 Weekly sync/summary.md")
        #expect(FolderWatcher.changed("/Meetings/Team/", FSEventStreamEventFlags(kFSEventStreamEventFlagItemRenamed), in: "/Meetings") == "Team")
        #expect(FolderWatcher.changed("/Meetings", changed, in: "/Meetings") == "")
        #expect(FolderWatcher.changed("/Meetings 2/Team/summary.md", changed, in: "/Meetings") == nil)
        #expect(FolderWatcher.changed("/Other/summary.md", changed, in: "/Meetings") == nil)
        #expect(FolderWatcher.changed("/Meetings/Team", FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs), in: "/Meetings") == nil)
        #expect(FolderWatcher.changed("/Meetings", FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged), in: "/Meetings") == nil)
    }
}
