import Darwin
import Foundation

/// Read-only access to the exact GGUF in Ollama's content-addressed store. Tags can point to
/// different quantizations or MLX weights, so a matching model name is not enough.
public actor OllamaModels {
    public static let shared = OllamaModels(directory: defaultDirectory, notes: LocalModels.directory)

    private let directory: URL
    /// Where what a check found is noted, so the next launch needn't read gigabytes again: Oatcake's
    /// own folder, never Ollama's.
    private let notes: URL
    private let checksum: @Sendable (URL, _ stopped: () -> Bool) throws -> String
    private var checked: [URL: (stamp: Stamp, matches: Bool)] = [:]
    /// A read that failed (the disk, not a mismatch) is tried again a minute later, not at every
    /// look: Settings looks every two seconds.
    private var failed: [URL: (stamp: Stamp, at: Date)] = [:]
    /// The reads under way, one a file, and who is waiting for each.
    private var reading: [URL: Reading] = [:]

    /// `checksum` is a test's when it counts the reads.
    init(directory: URL, notes: URL,
         checksum: @escaping @Sendable (URL, _ stopped: () -> Bool) throws -> String = { try ModelDownload.sha256(of: $0, stopped: $1) }) {
        self.directory = directory
        self.notes = notes
        self.checksum = checksum
    }

    static var defaultDirectory: URL {
        if let path = ProcessInfo.processInfo.environment["OLLAMA_MODELS"], !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ollama/models", isDirectory: true)
    }

    private nonisolated func blob(_ model: LocalModel) -> URL {
        directory.appendingPathComponent("blobs", isDirectory: true).appendingPathComponent("sha256-\(model.sha256)")
    }

    /// A cheap check for UI copy while the checksum hasn't been read yet.
    public nonisolated func hasCandidate(_ model: LocalModel) -> Bool {
        model.isOneFile && Stamp(blob(model))?.size == model.bytes
    }

    /// Verifies off the main actor. Never writes to Ollama's store, even on failure.
    public func verifiedFile(_ model: LocalModel) async -> URL? {
        // A model in several files can't be run from Ollama's store, where each is named by its checksum.
        guard !Task.isCancelled, model.isOneFile else { return nil }
        let file = blob(model)
        guard let stamp = Stamp(file), stamp.size == model.bytes else {
            checked.removeValue(forKey: file)
            return nil
        }
        if let previous = checked[file] ?? noted(model, file: file), previous.stamp == stamp {
            checked[file] = previous
            return previous.matches ? file : nil
        }
        if let failure = failed[file], failure.stamp == stamp, Date().timeIntervalSince(failure.at) < 60 { return nil }
        return await read(model, file, stamp) == true ? file : nil
    }

    /**
     * Whether the file is the one expected, from a read of it (nil when it couldn't be read, or was
     * changed meanwhile). It's read off this actor, so a question about another model isn't held up
     * by it, and once for everyone: whoever asks while it's under way waits for that read rather than
     * starting another. Someone who goes away (a screen that's closed) is told nil at once, and the
     * read goes on for the rest; once nobody is waiting for it, it's stopped part-way, and the next to
     * ask reads the file afresh.
     */
    private func read(_ model: LocalModel, _ file: URL, _ stamp: Stamp) async -> Bool? {
        let asker = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { answer in
                if reading[file] == nil {
                    let id = UUID(), checksum = checksum
                    let task = Task.detached {
                        let digest: Result<String, any Error>
                        do {
                            digest = .success(try await offTaskThreads(stoppable: { try checksum(file, $0) }))
                        } catch {
                            digest = .failure(error)
                        }
                        await self.finished(model, file, id, digest)
                    }
                    reading[file] = Reading(id: id, stamp: stamp, task: task)
                }
                reading[file]?.waiting[asker] = answer
                // Gone before it was waiting: its onCancel may have looked already.
                if Task.isCancelled { leave(file, asker) }
            }
        } onCancel: {
            Task { await self.leave(file, asker) }
        }
    }

    /// One who asked has gone: told nil, and the read is stopped if nobody else is waiting for it.
    private func leave(_ file: URL, _ asker: UUID) {
        guard let answer = reading[file]?.waiting.removeValue(forKey: asker) else { return }
        answer.resume(returning: nil)
        if reading[file]?.waiting.isEmpty == true { reading.removeValue(forKey: file)?.task.cancel() }
    }

    /// A read has ended: what it found is kept and noted, and everyone waiting for it is told. A read
    /// stopped because nobody was waiting has nobody to tell, and may have been followed by another.
    private func finished(_ model: LocalModel, _ file: URL, _ id: UUID, _ digest: Result<String, any Error>) {
        guard let ended = reading[file], ended.id == id else { return }
        reading.removeValue(forKey: file)
        var matches: Bool?
        switch digest {
        case .success(let digest):
            // Changed while it was read: the next look reads it again.
            guard Stamp(file) == ended.stamp else { break }
            let same = digest == model.sha256
            matches = same
            checked[file] = (ended.stamp, same)
            failed.removeValue(forKey: file)
            note(model, Note(path: file.path, stamp: ended.stamp, matches: same))
        case .failure(let error):
            // Stopped part-way isn't a failure: whoever asks next reads it through.
            if !isCancellation(error) { failed[file] = (ended.stamp, Date()) }
        }
        for answer in ended.waiting.values { answer.resume(returning: matches) }
    }

    /// Startup needs to tell a cancelled checksum read apart from a missing model.
    func fileForStartup(_ model: LocalModel) async throws -> URL {
        let file = await verifiedFile(model)
        try Task.checkCancellation()
        guard let file else { throw OatcakeError(modelNotDownloadedMessage) }
        return file
    }

    /// What the last check of this file found, as long as it was this file: a store moved elsewhere
    /// (OLLAMA_MODELS changed) is checked afresh.
    private func noted(_ model: LocalModel, file: URL) -> (stamp: Stamp, matches: Bool)? {
        guard let data = try? Data(contentsOf: noteFile(model)), let note = try? JSONDecoder().decode(Note.self, from: data),
              note.path == file.path else { return nil }
        return (note.stamp, note.matches)
    }

    private func note(_ model: LocalModel, _ note: Note) {
        guard let data = try? JSONEncoder().encode(note) else { return }
        try? FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
        try? data.write(to: noteFile(model), options: .atomic)
    }

    private nonisolated func noteFile(_ model: LocalModel) -> URL { notes.appendingPathComponent(model.file + ".ollama-checked") }

    private struct Reading {
        let id: UUID
        let stamp: Stamp
        let task: Task<Void, Never>
        var waiting: [UUID: CheckedContinuation<Bool?, Never>] = [:]
    }

    private struct Note: Codable {
        let path: String
        let stamp: Stamp
        let matches: Bool
    }

    /// The file as the disk describes it. Any change to it (rewritten, replaced, moved away and back)
    /// changes one of these, and means reading it again.
    private struct Stamp: Equatable, Codable {
        let device: dev_t
        let inode: ino_t
        let size: Int64
        let changedSeconds: Int
        let changedNanos: Int
        let modifiedSeconds: Int
        let modifiedNanos: Int

        init?(_ file: URL) {
            var info = stat()
            guard lstat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
            device = info.st_dev
            inode = info.st_ino
            size = info.st_size
            changedSeconds = info.st_ctimespec.tv_sec
            changedNanos = info.st_ctimespec.tv_nsec
            modifiedSeconds = info.st_mtimespec.tv_sec
            modifiedNanos = info.st_mtimespec.tv_nsec
        }
    }
}
