import CoreServices
import Foundation
import Testing
@testable import OatcakeCore

/// The folder watcher, with what macOS itself reports (FSEvents), in a folder made for each test.
@MainActor struct FolderWatcherTests {
    private final class Told { var count = 0 }

    /// A folder with a meeting in it, settled: what made it isn't reported to a watcher started after
    /// (macOS reports a change a few milliseconds after it, or at most a quarter of a second, on a busy Mac later).
    private func folder() async throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-watch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Team/2026-11-09 1000 Weekly sync"), withIntermediateDirectories: true)
        try "{}".write(to: dir.appendingPathComponent("Team/2026-11-09 1000 Weekly sync/meeting.json"), atomically: false, encoding: .utf8)
        try await Task.sleep(for: .seconds(1))
        return dir
    }

    /// Whether the watcher tells of a change made by `change`, waiting up to two seconds for it: well
    /// past the quarter of a second it gathers changes for, and the few milliseconds macOS takes.
    private func tells(_ told: Told, _ change: () throws -> Void) async throws -> Bool {
        try await Task.sleep(for: .milliseconds(300))
        told.count = 0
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

    /// A change to a file is told, however it's made; one only to hidden files (an atomic write's
    /// temporary file left behind, Finder's .DS_Store) isn't.
    @Test func hiddenFilesAloneAreNotTold() async throws {
        let dir = try await folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let meeting = dir.appendingPathComponent("Team/2026-11-09 1000 Weekly sync")
        let told = Told()
        let watcher = FolderWatcher(dir) { told.count += 1 }
        #expect(try await !tells(told) {
            try Data([0]).write(to: dir.appendingPathComponent(".DS_Store"))
            try Data([0]).write(to: meeting.appendingPathComponent(".DS_Store"))
            let temporary = meeting.appendingPathComponent(".summary.md.\(UUID().uuidString).tmp")
            try "Left behind".write(to: temporary, atomically: false, encoding: .utf8)
            try FileManager.default.removeItem(at: temporary)
        })
        let summary = meeting.appendingPathComponent("summary.md")
        #expect(try await tells(told) { try writeAtomic(summary, "The budget was agreed.\n") })
        #expect(try await tells(told) { try inPlace(summary, "The pricing was agreed.\n") })
        #expect(try await tells(told) { try FileManager.default.removeItem(at: summary) })
        #expect(try await tells(told) {
            try FileManager.default.moveItem(at: meeting, to: dir.appendingPathComponent("Team/2026-11-10 1000 Weekly sync"))
        })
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
        let watcher = FolderWatcher(dir, only: "prep.json") { told.count += 1 }
        #expect(try await !tells(told) {
            try Data(count: 1 << 16).write(to: models.appendingPathComponent("model.gguf.part"))
            try writeAtomic(dir.appendingPathComponent("calendars.json"), "[]")
            try Data([0]).write(to: dir.appendingPathComponent("prep.json.bak"))
        })
        #expect(try await tells(told) { try writeAtomic(prep, "{}") })
        #expect(try await tells(told) { try inPlace(prep, #"{"a":"b"}"#) })
        #expect(try await tells(told) { try FileManager.default.removeItem(at: prep) })
        _ = watcher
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
}
