import AVFoundation
import Foundation
@testable import OatcakeCore
import Testing

@Suite struct FilesTests {
    /// A file is replaced whole, and never written through: a link where the file should be is
    /// replaced, and what it pointed at is left alone.
    @Test func writesWholeAndNeverThroughALink() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-files-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let file = tmp.appendingPathComponent("summary.md")
        try writeAtomic(file, "first")
        try writeAtomic(file, "second", permissions: 0o600)
        #expect(readText(file) == "second")
        #expect(((try FileManager.default.attributesOfItem(atPath: file.path))[.posixPermissions] as? Int) == 0o600)
        // Nothing is left beside it.
        #expect(try FileManager.default.contentsOfDirectory(atPath: tmp.path) == ["summary.md"])

        let elsewhere = tmp.appendingPathComponent("elsewhere.txt"), link = tmp.appendingPathComponent("todo.md")
        try "untouched".write(to: elsewhere, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: elsewhere)
        try writeAtomic(link, "- [ ] Mine")
        #expect(readText(elsewhere) == "untouched")
        #expect(readText(link) == "- [ ] Mine")
        #expect(((try FileManager.default.attributesOfItem(atPath: link.path))[.type] as? FileAttributeType) == .typeRegular)
        // A folder that isn't there: said, and nothing made.
        #expect(throws: OatcakeError.self) { try writeAtomic(tmp.appendingPathComponent("no/such/file.md"), "x") }
    }

    /// Another process stuck holding the lock on a folder costs a change there a wait, not the change:
    /// it goes ahead without the lock. The wait is cut to a few tries here; it's 2,000 in Oatcake.
    @Test func aLockHeldForEverIsntWaitedForForEver() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-lock-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        // Held through a handle of its own, as another process would.
        let other = open(tmp.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        defer { close(other) }
        try #require(flock(other, LOCK_EX | LOCK_NB) == 0)
        let file = tmp.appendingPathComponent("todo.md")
        let started = Date()
        try holdingFolderLock(tmp, tries: 20) { try writeAtomic(file, "- [ ] Mine\n") }
        #expect(readText(file) == "- [ ] Mine\n")
        // It did wait: 20 sleeps of a millisecond at least.
        #expect(Date().timeIntervalSince(started) >= 0.02)
        // The other one still has the lock, and once it lets go it can be had again.
        let again = open(tmp.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        defer { close(again) }
        #expect(flock(again, LOCK_EX | LOCK_NB) != 0)
        flock(other, LOCK_UN)
        #expect(flock(again, LOCK_EX | LOCK_NB) == 0)
    }

    @Test func pathsStayInside() throws {
        let root = URL(fileURLWithPath: "/tmp/Meetings")
        #expect(try resolveInside(root, "Team/2026-11-05 1400 Weekly sync").path == "/tmp/Meetings/Team/2026-11-05 1400 Weekly sync")
        #expect(try resolveInside(root, "").path == "/tmp/Meetings")
        for outside in ["..", "../Meetings2", "Team/../../etc", "Team/../.."] {
            #expect(throws: OatcakeError.self) { try resolveInside(root, outside) }
        }
        #expect(relativePath(URL(fileURLWithPath: "/tmp/Meetings/Team/x"), to: root) == "Team/x")
        #expect(relativePath(root, to: root) == "")
    }

    /// Links are followed: one that leads out of the folder, nowhere, or round in a loop is refused,
    /// one that leads to another place inside it isn't, and the folder itself can be a link.
    @Test func pathsStayInsideThroughLinks() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("oatcake-links-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        let real = tmp.appendingPathComponent("Meetings")
        try fm.createDirectory(at: real.appendingPathComponent("Team"), withIntermediateDirectories: true)
        let root = tmp.appendingPathComponent("Chosen")
        try fm.createSymbolicLink(atPath: root.path, withDestinationPath: "Meetings")
        for (name, target) in [("Out", ".."), ("Nowhere", "Missing"), ("Loop", "Loop"), ("In", "Team")] {
            try fm.createSymbolicLink(atPath: real.appendingPathComponent(name).path, withDestinationPath: target)
        }
        for inside in ["", "Team", "In", "In/2026-11-05 1400 Weekly sync", "Not there yet/Weekly sync"] {
            #expect(try resolveInside(root, inside).path == root.appendingPathComponent(inside).standardizedFileURL.path)
        }
        for outside in ["Out", "Out/Meetings/Team", "Nowhere", "Nowhere/Weekly sync", "Loop"] {
            #expect(throws: OatcakeError.self) { try resolveInside(root, outside) }
        }

        // A file in a folder that's inside: the same, for the file itself.
        let team = root.appendingPathComponent("Team")
        try "Notes.".write(to: real.appendingPathComponent("Team/notes.md"), atomically: true, encoding: .utf8)
        try "Elsewhere.".write(to: tmp.appendingPathComponent("summary.md"), atomically: true, encoding: .utf8)
        for (name, target) in [("summary.md", "../../summary.md"), ("todo.md", "notes.md"), ("draft.md", "Missing.md")] {
            try fm.createSymbolicLink(atPath: real.appendingPathComponent("Team/\(name)").path, withDestinationPath: target)
        }
        #expect(fileInside(root, team, "summary.md") == nil && fileInside(root, team, "draft.md") == nil)
        for name in ["todo.md", "notes.md", "transcript.md"] {
            #expect(fileInside(root, team, name) == team.appendingPathComponent(name))
        }
    }

    /// A file with a byte that isn't UTF-8 is read as far as it can be, not as nothing.
    @Test func readsWhatItCan() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-read-\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: file) }
        try (Data("- [ ] Send the deck ".utf8) + Data([0xFF]) + Data("\n".utf8)).write(to: file)
        #expect(readText(file).hasPrefix("- [ ] Send the deck "))
        #expect(readText(file.appendingPathExtension("missing")) == "")
        #expect(parseISO("2026-11-05T14:00:02.682Z") != nil && parseISO("2026-11-05T14:00:02Z") != nil && parseISO("soon") == nil && parseISO(nil) == nil)
    }

    /// Work handed to offTaskThreads runs as work someone is waiting for, unless it asks for less.
    @Test func offTaskThreadsRunsAtThePriorityAskedFor() async {
        #expect(await offTaskThreads { qos_class_self() } == QOS_CLASS_USER_INITIATED)
        #expect(await offTaskThreads(priority: .utility) { qos_class_self() } == QOS_CLASS_UTILITY)
    }
}
