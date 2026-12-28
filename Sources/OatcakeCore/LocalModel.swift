// The language model that writes summaries, suggests names and answers questions runs on this Mac.
// It's one of Qwen's or Google's open models (Oatcake starts with the best of Qwen's that fits this
// Mac's memory), run by llama.cpp's server: a
// small program inside Oatcake that is started on this Mac's own address (127.0.0.1) when there's
// something to write and stopped when there's been nothing for a while. The model's file comes from a
// fixed revision on Hugging Face, and is checked against its SHA-256 when it arrives and again whenever
// its size or modification date has changed since. Until Oatcake has its own copy, Ollama's copy of the
// identical file is used where it is, read but never changed, once its SHA-256 matches. Nothing is
// sent anywhere.

import CryptoKit
import Foundation
import Security
import Synchronization

/// How a model's makers say to sample from it, for one way of asking. Every model takes min_p 0; what
/// differs is how hot it runs, how many of the likeliest tokens it picks from, and how much it's kept
/// from repeating itself.
public struct Sampling: Sendable, Equatable {
    let temperature: Double
    let topP: Double
    let topK: Int
    let presencePenalty: Double
}

/// One of the files a model needs besides its first: the rest of a model that comes in parts, or its
/// multi-token prediction layer. Fetched from a fixed revision and checked against its SHA-256, like the first.
struct ModelFile: Sendable, Equatable {
    let name: String
    let url: String
    let sha256: String
    let bytes: Int64
}

public struct LocalModel: Sendable, Identifiable, Equatable {
    public let id: String
    public let title: String
    /// What Settings says about it, so the choice can be made without knowing the names.
    public let detail: String
    public let file: String
    public let url: String
    public let sha256: String
    public let bytes: Int64
    /// What it needs in memory, in GB: this much to load, plus this much for every thousand tokens it
    /// can hold in mind at once. Measured with llama.cpp on Apple silicon.
    let baseMemory: Double
    let memoryPerThousandTokens: Double
    /// The least memory, in GB, a Mac needs for it to fit, whatever the figures above say: for a model
    /// that hasn't been tried on a Mac with less. Nil for the rest.
    var minimumMemory: Double? = nil
    /// The tokens it reads as it was trained to. Beyond them the window is stretched (YaRN), which
    /// Qwen says to do only when a text needs it.
    let nativeContext: Int
    /// Its makers' sampling with reasoning on, and with it off.
    let thinking: Sampling
    let direct: Sampling
    /// Room for one request's reasoning and reply together. A model that reasons at length needs
    /// more, or its reply is cut off.
    let replyTokens: Int
    /// Kept for the people who chose it: a newer model does its job better, and it's never recommended.
    public let legacy: Bool
    /// Which tasks it reasons through, as it's set up when it's chosen: what suited it in Oatcake's
    /// tests, which looked for a summary within two minutes on a 2023 MacBook Pro (M3 Pro).
    public let reasoning: LlmConfig.Reasoning
    /// Oatcake's own summary instructions for it, when they aren't the ones every other model has
    /// (defaultSummaryInstructions): what it's told when you haven't written yours. Nil for the rest.
    var summaryInstructions: String? = nil
    /// The rest of its files, when it comes in parts. llama.cpp is started with the first and finds
    /// these beside it by their names.
    var parts: [ModelFile] = []
    /// Its multi-token prediction layer, when it has one. It drafts the next few tokens and the model
    /// checks them in one step, which writes faster: Qwen4 wrote a quarter faster with it in Oatcake's
    /// tests. A drafted token is kept only when the model, sampling as it would without it, picks the same.
    var mtp: ModelFile? = nil

    /// Every file it needs, the one llama.cpp is started with first.
    var files: [ModelFile] { [ModelFile(name: file, url: url, sha256: sha256, bytes: bytes)] + parts + (mtp.map { [$0] } ?? []) }
    /// Ollama keeps a model as one file, so only a model that is one file can be Ollama's.
    var isOneFile: Bool { parts.isEmpty && mtp == nil }

    public var downloadSize: String { String(format: "%.1f GB", Double(files.reduce(0) { $0 + $1.bytes }) / 1e9) }

    /// GB of memory with room for `context` tokens.
    func memory(context: Int) -> Double { baseMemory + memoryPerThousandTokens * Double(context) / 1000 }

    /// How many times over a window stretches the positions the model was trained on (YaRN): 1 when
    /// it's within them. Only for a text that needs it, and no further than it needs (Qwen's own advice).
    func stretch(_ context: Int) -> Int { max(1, Int((Double(context) / Double(nativeContext)).rounded(.up))) }

    /// Whether a server running with one window can do a job that needs another: it has to be big
    /// enough, and stretched just as far as the job needs. A stretched window reads a shorter text
    /// a little worse, so a job that fits the model's own window never borrows one.
    func serves(running: Int, needed: Int) -> Bool { running >= needed && stretch(running) == stretch(needed) }
}

/// Qwen3's sampling (its model cards): cooler with reasoning on than off.
private let qwen3 = (thinking: Sampling(temperature: 0.6, topP: 0.95, topK: 20, presencePenalty: 1.5),
                     direct: Sampling(temperature: 0.7, topP: 0.8, topK: 20, presencePenalty: 1.5))

/// Qwen3.5's and Qwen3.6's (their model cards): hotter with reasoning on.
private let qwen35 = (thinking: Sampling(temperature: 1.0, topP: 0.95, topK: 20, presencePenalty: 1.5),
                      direct: Sampling(temperature: 0.7, topP: 0.8, topK: 20, presencePenalty: 1.5))

/// Qwen4's (its model card): hotter with reasoning on, and no presence penalty then.
private let qwen4 = (thinking: Sampling(temperature: 1.0, topP: 0.95, topK: 20, presencePenalty: 0),
                     direct: Sampling(temperature: 0.7, topP: 0.8, topK: 20, presencePenalty: 1.5))

/// Gemma 4's (its model card): the same with reasoning on or off.
private let gemma4 = Sampling(temperature: 1.0, topP: 0.95, topK: 64, presencePenalty: 0)

/// Qwen3.5 and Qwen3.6 reason for 6,000 to 10,000 tokens before a summary: several minutes on a
/// slower Mac, for summaries no better than they write without it. They start with it off, and so
/// does Gemma 4, which took two to three times as long with it on.
private let reasonsNothing = LlmConfig.Reasoning(summary: false, todos: false, names: false, ask: false, sharing: false)

/// Qwen4 reasons before a summary (and a call's chapters, which go with it) and its to-dos,
/// and drafts for sharing start as summaries do. Without it, it got dates wrong in Oatcake's tests
/// ("Monday the thirtieth" written as 30 December) and its to-do lists left out a task; with it, its
/// summaries had the fewest mistakes of any model, and its to-do lists had the dates and the task.
/// It named voices and answered Ask's questions right without it.
private let qwen4Reasons = LlmConfig.Reasoning(summary: true, todos: true, names: false, ask: false, sharing: true)

public enum LocalModels {
    /// What a model server of your own is planned for when you haven't said how much it holds:
    /// Qwen3's own window, which most models people run themselves can take.
    public static let nativeContext = 32_768
    static let contexts = [8_192, 12_288, 16_384, 24_576, 32_768, 49_152, 65_536, 98_304, 131_072]

    /// Qwen's newer models first, best first: the first that fits a Mac is the one it starts with,
    /// and Qwen3.5 4B fits every Mac Oatcake runs on. Qwen4 comes after Qwen3.6, so it's only ever
    /// chosen: it needs more of a Mac than Qwen3.6 does, and it's slow with the reasoning it starts
    /// with. Then Google's Gemma 4, to choose instead, and Qwen3, kept for those who chose it. Qwen publishes the newer families' weights but not GGUF
    /// files, so theirs are llama.cpp's own conversions (ggml-org). Qwen3.5's and Qwen3.6's were checked
    /// by converting Qwen's weights again with llama.cpp's published steps; Qwen4's hasn't been yet.
    /// Gemma's are Google's own.
    public static let all: [LocalModel] = [
        LocalModel(id: "qwen3.6-35b-a3b", title: "Qwen3.6 35B-A3B",
                   detail: "By Alibaba. One of the most accurate in Oatcake’s tests, with full summaries and to-do lists, and quick for its size. 20.5 GB to download; needs a Mac with 32 GB of memory or more.",
                   file: "Qwen3.6-35B-A3B-Q4_K_M.gguf",
                   url: "https://huggingface.co/ggml-org/Qwen3.6-35B-A3B-GGUF/resolve/52f9f9b8052fb9c8b69bba4a95eda0f319ac3d2a/Qwen3.6-35B-A3B-Q4_K_M.gguf",
                   sha256: "f4ffe03c9139e6a905a5d346f77d9fabdd179367c3280dfd005d1e75ca5ed8c8", bytes: 20_542_732_576,
                   baseMemory: 20.9, memoryPerThousandTokens: 0.020, nativeContext: 262_144,
                   thinking: qwen35.thinking, direct: qwen35.direct, replyTokens: 16_384, legacy: false, reasoning: reasonsNothing),
        // It comes in three parts (the second holds a table llama.cpp reads from disk as it needs it,
        // rather than keeping it in memory), and with a multi-token prediction layer of its own. Its
        // memory is the Mac's wired memory above idle with that layer, at 16,384, 49,152 and 98,304
        // tokens (the layer's share is about 2 GB). By that it would fit a Mac with 32 GB, but it hasn't
        // been tried on one, where the table read from disk may be read again and again, so it needs
        // 36 GB. Its summaries' reasoning ran to 15,500 tokens in Oatcake's tests, so it has twice the
        // others' room.
        LocalModel(id: "qwen4-35b-a3b", title: "Qwen4 35B-A3B",
                   detail: "By Alibaba. The newest, and one of the most accurate in Oatcake’s tests, but for high-end Macs: it thinks each summary through first, which takes many minutes on others. 34.9 GB to download; needs a Mac with 36 GB of memory or more.",
                   file: "Qwen4-35B-A3B-Q4_K_M-00001-of-00003.gguf",
                   url: "https://huggingface.co/ggml-org/Qwen4-35B-A3B-GGUF/resolve/d41263c4956a3c8eaec6b6f3b7139b0f82fb7f2e/Qwen4-35B-A3B-Q4_K_M-00001-of-00003.gguf",
                   sha256: "3541f3a49fa532033534566924d059f408365636fb0bb7e43743e3a1868e972c", bytes: 10_948_032,
                   baseMemory: 22.7, memoryPerThousandTokens: 0.022, minimumMemory: 36, nativeContext: 1_048_576,
                   thinking: qwen4.thinking, direct: qwen4.direct, replyTokens: 32_768, legacy: false, reasoning: qwen4Reasons,
                   summaryInstructions: qwen4SummaryInstructions,
                   parts: [
                       ModelFile(name: "Qwen4-35B-A3B-Q4_K_M-00002-of-00003.gguf",
                                 url: "https://huggingface.co/ggml-org/Qwen4-35B-A3B-GGUF/resolve/d41263c4956a3c8eaec6b6f3b7139b0f82fb7f2e/Qwen4-35B-A3B-Q4_K_M-00002-of-00003.gguf",
                                 sha256: "5adee87dac6970b651dae0221d822f8ffbe99f3dbd49b9f654c750ae091a0634", bytes: 27_989_660_224),
                       ModelFile(name: "Qwen4-35B-A3B-Q4_K_M-00003-of-00003.gguf",
                                 url: "https://huggingface.co/ggml-org/Qwen4-35B-A3B-GGUF/resolve/d41263c4956a3c8eaec6b6f3b7139b0f82fb7f2e/Qwen4-35B-A3B-Q4_K_M-00003-of-00003.gguf",
                                 sha256: "70d8ede707bb6c36bdd91c3d728b76378e61a991177cdcc7b65bee70dde5f5e7", bytes: 4_897_230_240),
                   ],
                   mtp: ModelFile(name: "mtp-Qwen4-35B-A3B-Q8_0.gguf",
                                  url: "https://huggingface.co/ggml-org/Qwen4-35B-A3B-GGUF/resolve/d41263c4956a3c8eaec6b6f3b7139b0f82fb7f2e/mtp-Qwen4-35B-A3B-Q8_0.gguf",
                                  sha256: "665a2bdff3350c3fece326cb27c93d181ef1a24eeaf7490cc07b9127714ab0e4", bytes: 2_006_806_176)),
        LocalModel(id: "qwen3.5-4b", title: "Qwen3.5 4B",
                   detail: "By Alibaba. Small and quick, for Macs with less than 32 GB of memory, but it made more mistakes than the larger new models in Oatcake’s tests. As it starts, it leaves voices for you to name rather than suggesting names. 3.0 GB to download.",
                   file: "Qwen3.5-4B-Q4_K_M.gguf",
                   url: "https://huggingface.co/ggml-org/Qwen3.5-4B-GGUF/resolve/8d43d974efc48399cb58957ad49c8b26bf5a109c/Qwen3.5-4B-Q4_K_M.gguf",
                   sha256: "217002fa8008ef4fc6d548353a3aebef055a96e6ff8e0e2c0953ef8254a89c14", bytes: 3_032_091_584,
                   baseMemory: 3.2, memoryPerThousandTokens: 0.033, nativeContext: 262_144,
                   thinking: qwen35.thinking, direct: qwen35.direct, replyTokens: 16_384, legacy: false, reasoning: reasonsNothing),
        LocalModel(id: "gemma-4-26b-a4b", title: "Gemma 4 26B-A4B",
                   detail: "By Google. The quickest in Oatcake’s tests and one of the most accurate, but its summaries are brief and its to-do lists left out a task the others caught. 14.4 GB to download; needs a Mac with 24 GB of memory or more.",
                   file: "gemma-4-26B_q4_0-it.gguf",
                   url: "https://huggingface.co/google/gemma-4-26B-A4B-it-qat-q4_0-gguf/resolve/d1c082be9cf3c8a514acf63b8761f4b41935842e/gemma-4-26B_q4_0-it.gguf",
                   sha256: "3eca3b8f6d7baf218a7dd6bba5fb59a56ee25fe2d567b6f5f589b4f697eca51d", bytes: 14_439_363_584,
                   baseMemory: 15.5, memoryPerThousandTokens: 0.028, nativeContext: 262_144,
                   thinking: gemma4, direct: gemma4, replyTokens: 16_384, legacy: false, reasoning: reasonsNothing),
        LocalModel(id: "gemma-4-12b", title: "Gemma 4 12B",
                   detail: "By Google. Fairly accurate in Oatcake’s tests, with full summaries, but the slowest of these models. 7.0 GB to download; needs a Mac with 16 GB of memory or more.",
                   file: "gemma-4-12b-it-qat-q4_0.gguf",
                   url: "https://huggingface.co/google/gemma-4-12B-it-qat-q4_0-gguf/resolve/29d097773436b69ff9feafd636ab4cf873786537/gemma-4-12b-it-qat-q4_0.gguf",
                   sha256: "93567e57a8fe10b23569b9d9ec38cd005deedf71e29477c421a4b83f418a538b", bytes: 6_975_879_296,
                   baseMemory: 8.5, memoryPerThousandTokens: 0.022, nativeContext: 262_144,
                   thinking: gemma4, direct: gemma4, replyTokens: 16_384, legacy: false, reasoning: reasonsNothing),
        LocalModel(id: "qwen3-8b", title: "Qwen3 8B",
                   detail: "By Alibaba. Oatcake’s earlier choice for Macs with 16 GB of memory or more. How accurate it was varied widely between Oatcake’s tests, and it’s slower than most of the newer models. 5.0 GB to download.",
                   file: "Qwen3-8B-Q4_K_M.gguf",
                   url: "https://huggingface.co/Qwen/Qwen3-8B-GGUF/resolve/7c41481f57cb95916b40956ab2f0b139b296d974/Qwen3-8B-Q4_K_M.gguf",
                   sha256: "d98cdcbd03e17ce47681435b5150e34c1417f50b5c0019dd560e4882c5745785", bytes: 5_027_783_488,
                   baseMemory: 5.0, memoryPerThousandTokens: 0.14, nativeContext: 32_768,
                   thinking: qwen3.thinking, direct: qwen3.direct, replyTokens: replyTokens, legacy: true, reasoning: LlmConfig.Reasoning()),
        LocalModel(id: "qwen3-4b", title: "Qwen3 4B",
                   detail: "By Alibaba. Oatcake’s earlier choice for Macs with 8 GB of memory. It made more mistakes than most of the newer models in Oatcake’s tests. 2.5 GB to download.",
                   file: "Qwen3-4B-Q4_K_M.gguf",
                   url: "https://huggingface.co/Qwen/Qwen3-4B-GGUF/resolve/bc640142c66e1fdd12af0bd68f40445458f3869b/Qwen3-4B-Q4_K_M.gguf",
                   sha256: "7485fe6f11af29433bc51cab58009521f205840f5b4ae3a32fa7f92e8534fdf5", bytes: 2_497_280_256,
                   baseMemory: 2.6, memoryPerThousandTokens: 0.14, nativeContext: 32_768,
                   thinking: qwen3.thinking, direct: qwen3.direct, replyTokens: replyTokens, legacy: true, reasoning: LlmConfig.Reasoning()),
    ]

    public static func find(_ id: String) -> LocalModel? { all.first { $0.id == id } }

    /// This Mac's memory in GB.
    public static var physicalMemory: Double { Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824 }

    /// The model to start with: the first in the list (they're best first) that isn't kept only for
    /// those who chose it and fits this Mac, or the smallest if none does.
    public static func recommended(memory: Double = physicalMemory) -> LocalModel {
        all.first { !$0.legacy && fits($0, memory: memory) } ?? all.filter { !$0.legacy }.min { $0.baseMemory < $1.baseMemory }!
    }

    /// Whether the model fits this Mac with room for an hour-long call, and the Mac has the least
    /// memory the model asks for, if it asks (minimumMemory).
    public static func fits(_ model: LocalModel, memory: Double = physicalMemory) -> Bool {
        model.memory(context: 16_384) <= allowed(memory) && memory >= (model.minimumMemory ?? 0)
    }

    /// The most tokens the model can be given at once on this Mac. The rest of the Mac keeps some
    /// memory back: 6 GB, or 3 GB on a Mac that only has 8.
    public static func maxContext(_ model: LocalModel, memory: Double = physicalMemory) -> Int {
        contexts.last { model.memory(context: $0) <= allowed(memory) } ?? contexts[0]
    }

    private static func allowed(_ memory: Double) -> Double { memory - (memory >= 15.5 ? 6 : 3) }

    /// The smallest window that holds a prompt of this many tokens and its reply.
    public static func context(forTokens tokens: Int) -> Int { contexts.first { $0 >= tokens } ?? contexts.last! }

    /**
     * A rough count of the tokens in a text, meant to err on the high side: a request bigger than its
     * estimate can have its reply cut short. By its bytes, 3.3 to a token, which is high for English
     * (about four characters a token), Arabic, Russian, Chinese, Japanese and Korean. What Qwen's
     * tokenizers cut finer counts for more: a digit and a square bracket are a token each, and the blank
     * line between two turns is one, which adds up when the turns are short, as each starts with its
     * "[12:34]"; and with Qwen3's, so is nearly every Greek letter, and each sign of Hindi's script is a
     * little over one. The counts are in
     * tokenEstimateIsntUnderTheRealCount. It's still low for some languages written in accented Latin
     * letters: Czech, Finnish and Lithuanian come to about three quarters of Qwen3's count.
     */
    public static func tokens(in text: String) -> Int {
        // In tenths of a byte's worth, so an ordinary text comes to what its bytes alone do.
        var size = 0
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x30...0x39, 0x5B, 0x5D, 0x0370...0x03FF: size += bytesPerTenTokens
            case 0x0A: size += bytesPerTenTokens / 2
            case 0x0900...0x097F: size += 40
            default: size += 10 * UTF8.width(scalar)
            }
        }
        return size / bytesPerTenTokens + 1
    }

    /// About how much text that many tokens is, by the bytes alone.
    static func bytes(forTokens tokens: Int) -> Int { tokens * bytesPerTenTokens / 10 }

    /// 3.3 bytes of text to a token.
    private static let bytesPerTenTokens = 33

    /// Where the models' files are kept. The functions below look there unless told another folder (a test's).
    public static var directory: URL { Paths.models.appendingPathComponent("llm", isDirectory: true) }
    public static func file(_ model: LocalModel, in directory: URL = directory) -> URL { directory.appendingPathComponent(model.file) }

    public static func isDownloaded(_ model: LocalModel, in directory: URL = directory) -> Bool {
        model.files.allSatisfy { size(of: directory.appendingPathComponent($0.name)) == $0.bytes }
    }

    static func size(of file: URL) -> Int64? { (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int64 }

    /// Whether the model can be started without downloading it: Oatcake's own copy is here, or Ollama
    /// has the identical file. Asked before starting a download or waiting for one, so neither
    /// happens when Ollama's copy will do. The first look at Ollama's copy reads all of it, so this
    /// isn't for a view's body.
    public static func isReady(_ model: LocalModel, in directory: URL = directory, ollama: OllamaModels = .shared) async -> Bool {
        if isDownloaded(model, in: directory) { return true }
        return await ollama.verifiedFile(model) != nil
    }

    /// Whether a download of the model was left part-way: one of its files so far is still on the disk.
    public static func hasPartialDownload(_ model: LocalModel, in directory: URL = directory) -> Bool {
        model.files.contains { FileManager.default.exists(partialFile($0, in: directory)) }
    }

    public static func removePartialDownload(_ model: LocalModel, in directory: URL = directory) {
        for each in model.files { delete(partialFile(each, in: directory)) }
    }

    private static func partialFile(_ file: ModelFile, in directory: URL) -> URL {
        directory.appendingPathComponent(file.name).appendingPathExtension("part")
    }

    /// Removes a model's files (and a download of them that was left part-way).
    public static func remove(_ model: LocalModel, in directory: URL = directory) {
        for each in model.files { remove(directory.appendingPathComponent(each.name)) }
        removePartialDownload(model, in: directory)
    }

    private static func remove(_ file: URL) {
        delete(file)
        delete(checkedNote(file))
    }

    private static func delete(_ file: URL) {
        orLog(.models, "Deleting a model's file", missingIsFine: true) { try FileManager.default.removeItem(at: file) }
    }

    /**
     * Checks each of the model's files against its SHA-256 before it's started, when its size or
     * modification date has changed since the last check that it passed (reading 5 GB every time
     * would hold up every summary). A file that doesn't match is thrown away, to be downloaded again;
     * the others stay.
     */
    static func verify(_ model: LocalModel, in directory: URL = directory, stopped: () -> Bool = { Task.isCancelled }) throws {
        for each in model.files {
            let file = directory.appendingPathComponent(each.name)
            guard let stamp = stamp(of: file) else { throw OatcakeError(modelNotDownloadedMessage) }
            if (try? String(contentsOf: checkedNote(file), encoding: .utf8)) == stamp { continue }
            guard try ModelDownload.sha256(of: file, stopped: stopped) == each.sha256 else {
                remove(file)
                throw OatcakeError("The language model’s file had changed since it was downloaded, so it was thrown away. It’s downloaded again the next time it’s needed.")
            }
            noteChecked(file)
        }
    }

    /// Notes the size and modification date of one of a model's files that has just passed its check.
    static func noteChecked(_ file: URL) {
        guard let stamp = stamp(of: file) else { return }
        orLog(.models, "Noting that a model's file passed its check") { try stamp.write(to: checkedNote(file), atomically: true, encoding: .utf8) }
    }

    private static func checkedNote(_ file: URL) -> URL { file.appendingPathExtension("checked") }

    private static func stamp(of file: URL) -> String? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              let size = attributes[.size] as? Int64, let modified = attributes[.modificationDate] as? Date else { return nil }
        return "\(size) \(modified.timeIntervalSince1970)"
    }
}

public let modelNotDownloadedMessage = "The language model isn’t downloaded yet. Settings › Models shows how far it has got, and can start it again."

/// One of a model's files came down whole but isn't the file expected. It has been thrown away, and
/// it isn't fetched again by itself (ModelDownload.tryingAgain), nor for whatever needs the model
/// next until someone asks (ModelDownload.fetchTryingAgain): the same gigabytes would most likely
/// come down the same way.
public struct ModelDownloadMismatch: LocalizedError, Equatable {
    let title: String
    public var errorDescription: String? { "The download of \(title) didn’t match its checksum, so it was thrown away. Try again." }
}

/// Downloads a model's files, carrying on from where an earlier attempt stopped, and checks each is the
/// file that was expected before putting it in place.
// Sendable by arrangement: its state is set up before the download is resumed and after that is only
// touched from the session's own delegate queue, which runs one callback at a time. The continuation
// is the exception, set from the task that waits: it's behind a lock, and whoever takes it resumes it.
public final class ModelDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let source: ModelFile
    private let title: String
    private let part: URL
    /// The bytes of the model's other files already here, and of all of them: progress is the whole model's.
    private let before: Int64
    private let total: Int64
    private let progress: @Sendable (Double) -> Void
    private var handle: FileHandle?
    private var received: Int64 = 0
    private var reported = -1.0
    private var failure: Error?
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private func takeContinuation() -> CheckedContinuation<Void, Error>? {
        lock.withLock {
            defer { continuation = nil }
            return continuation
        }
    }

    private init(_ source: ModelFile, of model: LocalModel, part: URL, before: Int64, total: Int64, progress: @escaping @Sendable (Double) -> Void) {
        self.source = source
        self.title = model.title
        self.part = part
        self.before = before
        self.total = total
        self.progress = progress
    }

    /// Downloads the model's files to where Oatcake keeps them (`file`, where the first goes, is
    /// somewhere else only in tests; the rest go beside it). While each is on its way it's
    /// "<name>.part"; it's only given its name once it's whole and its SHA-256 is the one expected.
    /// `available` is the room on the disk, in bytes, when a test wants to say.
    public static func fetch(_ model: LocalModel, to file: URL? = nil, available: Int64? = nil, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await fetch(model, to: file, available: available, ollama: .shared, progress: progress)
    }

    /// Downloads the model (fetch), and tries again by itself when the connection drops part-way, a
    /// little later each time: the file carries on from where it stopped. Once one has come down whole
    /// but wasn't the file expected, it isn't fetched again for whatever needs the model next, which
    /// is told why instead, until someone asks for it again (`asked`, from Settings › Models) or
    /// Oatcake is next opened: each summary, question and brief would fetch the same gigabytes, most
    /// likely the same way.
    public static func fetchTryingAgain(_ model: LocalModel, asked: Bool, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await fetchTryingAgain(model, asked: asked, after: [.seconds(5), .seconds(15), .seconds(45)]) { reached in
            try await fetch(model) { fraction in
                reached(fraction)
                progress(fraction)
            }
        }
    }

    static func fetchTryingAgain(_ model: LocalModel, asked: Bool, after waits: [Duration],
                                 _ attempt: (_ reached: @escaping @Sendable (Double) -> Void) async throws -> Void) async throws {
        if asked {
            mismatched.withLock { $0[model.id] = nil }
        } else if let earlier = mismatched.withLock({ $0[model.id] }) {
            throw earlier
        }
        do {
            try await tryingAgain(after: waits, attempt)
        } catch let mismatch as ModelDownloadMismatch {
            mismatched.withLock { $0[model.id] = mismatch }
            throw mismatch
        }
    }

    /// The models whose download came down whole but wasn't the file expected, in this run of
    /// Oatcake, by model (fetchTryingAgain).
    private static let mismatched = Mutex<[String: ModelDownloadMismatch]>([:])

    /**
     * Runs `attempt` (a download), and runs it again after each of `waits` in turn while it stops
     * part-way. Not after Stop, not when the download never got going (no room on the disk, a
     * refusal from the server), and not when it failed after it was whole: above all, when what came
     * down whole wasn't the file expected (ModelDownloadMismatch). That's told by the error, as how
     * far a download says it has got stops a little short of the end. `attempt` says how far it has
     * got through `reached`. How far is the furthest any attempt got: one made while the connection
     * is still down gets nothing, and it's the outage that the later waits are for.
     */
    static func tryingAgain(after waits: [Duration], _ attempt: (_ reached: @escaping @Sendable (Double) -> Void) async throws -> Void) async throws {
        var waits = waits
        let reached = Furthest()
        while true {
            do {
                return try await attempt { reached.note($0) }
            } catch {
                if isCancellation(error) { throw error }
                let dropped = reached.value >= 0 && reached.value < 0.999 && !(error is ModelDownloadMismatch)
                guard dropped, !waits.isEmpty else { throw error }
                try await Task.sleep(for: waits.removeFirst())
            }
        }
    }

    static func fetch(_ model: LocalModel, to file: URL?, available: Int64?, ollama: OllamaModels,
                      progress: @escaping @Sendable (Double) -> Void) async throws {
        let first = file ?? LocalModels.file(model)
        let directory = first.deletingLastPathComponent()
        let places = model.files.map { (source: $0, file: $0.name == model.file ? first : directory.appendingPathComponent($0.name)) }
        let missing = places.filter { LocalModels.size(of: $0.file) != $0.source.bytes }
        if missing.isEmpty { return }
        try Task.checkCancellation()
        let sharedFile = await ollama.verifiedFile(model)
        try Task.checkCancellation()
        if sharedFile != nil { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Said before it starts, rather than found out when the disk fills: what's still to come, and a gigabyte to spare.
        let toCome = missing.reduce(Int64(0)) { sum, each in
            sum + each.source.bytes - min(each.source.bytes, LocalModels.size(of: each.file.appendingPathExtension("part")) ?? 0)
        }
        let free = available ?? (try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
        if toCome > 0, let free, free < toCome + 1_000_000_000 {
            let gb = { (bytes: Int64) in String(format: "%.1f GB", Double(bytes) / 1e9) }
            throw OatcakeError("There isn’t room on this Mac to download \(model.title): it needs \(gb(toCome + 1_000_000_000)) free, and there’s \(gb(max(0, free))). Free some space, then try again.")
        }
        let total = model.files.reduce(Int64(0)) { $0 + $1.bytes }
        var here = total - missing.reduce(Int64(0)) { $0 + $1.source.bytes }
        for (source, file) in missing {
            let download = ModelDownload(source, of: model, part: file.appendingPathExtension("part"), before: here, total: total, progress: progress)
            do {
                try await download.run()
                let part = download.part
                guard try await offTaskThreads(stoppable: { try ModelDownload.sha256(of: part, stopped: $0) }) == source.sha256 else {
                    try? FileManager.default.removeItem(at: download.part)
                    throw ModelDownloadMismatch(title: model.title)
                }
            } catch {
                if isCancellation(error) { throw error }
                // Ollama may have got the same file meanwhile, and it does instead. Only a transfer that
                // failed falls back on it: one that finished is kept, because Ollama's copy can be removed
                // in Ollama at any time, and gigabytes thrown away would have to come down again.
                let newlyShared = await ollama.verifiedFile(model)
                try Task.checkCancellation()
                guard newlyShared != nil else { throw error }
                // A partial we can't remove shouldn't stop us using a verified model.
                try? FileManager.default.removeItem(at: download.part)
                return
            }
            try? FileManager.default.removeItem(at: file)
            try FileManager.default.moveItem(at: download.part, to: file)
            LocalModels.noteChecked(file)
            here += source.bytes
        }
        progress(1)
    }

    private func run() async throws {
        guard let url = URL(string: source.url) else { throw OatcakeError("The model’s address isn’t valid.") }
        let have = LocalModels.size(of: part) ?? 0
        if have == source.bytes { return }
        if have > source.bytes { try? FileManager.default.removeItem(at: part) }
        var request = URLRequest(url: url)
        if have > 0, have < source.bytes { request.setValue("bytes=\(have)-", forHTTPHeaderField: "Range") }
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.dataTask(with: request)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                lock.withLock { continuation = c }
                // Stopped before it began: the cancel may have come before there was anything for
                // it to finish, so it's finished here and never started.
                if Task.isCancelled {
                    takeContinuation()?.resume(throwing: CancellationError())
                } else {
                    task.resume()
                }
            }
        } onCancel: {
            task.cancel()
        }
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                           completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        do {
            if status == 206 {
                // Carrying on from the part that's already here.
                let h = try FileHandle(forWritingTo: part)
                received = Int64(try h.seekToEnd())
                handle = h
            } else if status == 200 {
                FileManager.default.createFile(atPath: part.path, contents: nil)
                handle = try FileHandle(forWritingTo: part)
                received = 0
            } else {
                throw OatcakeError("The download of \(title) failed (HTTP \(status)).", cause: httpStatus(status))
            }
            completionHandler(.allow)
        } catch {
            failure = error
            completionHandler(.cancel)
        }
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do {
            try handle?.write(contentsOf: data)
            received += Int64(data.count)
            // Told a thousand times at most, not once for every packet.
            let fraction = min(0.999, Double(before + received) / Double(total))
            if fraction - reported >= 0.001 {
                reported = fraction
                progress(fraction)
            }
        } catch {
            failure = error
            dataTask.cancel()
        }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        try? handle?.close()
        handle = nil
        let continuation = takeContinuation()
        if let failure {
            continuation?.resume(throwing: failure)
        } else if let error {
            let stopped = (error as? URLError)?.code == .cancelled
            continuation?.resume(throwing: stopped ? CancellationError() as Error : OatcakeError("The download of \(title) stopped: \(error.localizedDescription) It carries on from where it got to when you try again."))
        } else if received != source.bytes {
            continuation?.resume(throwing: OatcakeError("The download of \(title) stopped early. It carries on from where it got to when you try again."))
        } else {
            continuation?.resume()
        }
    }

    /// `stopped` says when to stop part-way: when this task is cancelled, or for a read on a thread of
    /// its own, when the task waiting for it is (offTaskThreads(stoppable:)).
    static func sha256(of file: URL, stopped: () -> Bool = { Task.isCancelled }) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            if stopped() { throw CancellationError() }
            guard let chunk = try handle.read(upToCount: 8 << 20), !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// How far a download got in any of its attempts, noted from whichever thread reports it.
private final class Furthest: @unchecked Sendable {
    private let lock = NSLock()
    private var fraction = -1.0
    var value: Double { lock.withLock { fraction } }
    func note(_ f: Double) { lock.withLock { fraction = max(fraction, f) } }
}

/**
 * A piece of work that asks Oatcake's own model for something (a summary, name suggestions, Ask's
 * answer), as the queue for the model sees it (ModelServer.lease). Work in the background sets it
 * for a stretch with `ModelJob.$current.withValue`, so the core's functions in between needn't pass
 * it on; Ask gives its own to withModel.
 */
public struct ModelJob: Sendable {
    /// What it's doing, said to whoever waits behind it: "writing the summary of “Weekly sync”".
    /// Nil when there's nothing to say.
    public var doing: String?
    /// Someone is at the screen waiting for it (Ask): it goes before the background work that's
    /// waiting. Not before the job that has the model, which finishes first.
    public var first: Bool
    /// Told when it has to wait its turn, with what the job that has the model is doing, and again
    /// when that changes; then that the wait is over. Not told anything when it doesn't wait.
    public var waiting: @Sendable (ModelWait) -> Void

    public init(doing: String? = nil, first: Bool = false, waiting: @escaping @Sendable (ModelWait) -> Void = { _ in }) {
        self.doing = doing
        self.first = first
        self.waiting = waiting
    }

    /// The job the work under way is part of: background work that says nothing, unless it's set.
    @TaskLocal public static var current = ModelJob()
}

/// How a job's wait for the model is going.
public enum ModelWait: Sendable, Equatable {
    /// Waiting its turn behind a job doing this (its `doing`; nil when it doesn't say).
    case behind(String?)
    /// Its turn has come, or it has stopped waiting (its task was cancelled).
    case over
}

/**
 * Runs llama.cpp's server for one model: started when something needs the model, on this Mac's own
 * address and a port nobody else is using, with a key made up for the occasion, so that a web page
 * or another account on the Mac can't use it. It has one slot (`-np 1`), so it works on one request
 * at a time, and keeps the prompt of the last one it read. So the model is lent to one job at a
 * time, for all of that job's requests (lease): a summary's to-dos, chapters and tags come straight
 * after its summary, about the same transcript, which the server then doesn't read again; and only
 * one request is ever sent at once, whatever llama.cpp would do with a second. Jobs waiting take
 * their turns in the order they asked, except that Ask's go first: a question waits for the job
 * that has the model, not for everything queued behind it. A job that needs a bigger window (or
 * the other model) restarts the server when its turn comes.
 */
public actor ModelServer {
    public static let shared = ModelServer()
    /// Search by meaning's own server (Meaning.swift): a second llama.cpp, for its model alone, so
    /// the language model needn't be stopped for it or a question wait behind a summary for it.
    public static let embedding = ModelServer(name: embeddingName)
    /// What the embedding server's note of its process and its log are called (stopLeftover).
    public static let embeddingName = "embedding-server"

    /// The shell the server runs under (watcher), and Oatcake's end of the pipe on its standard input.
    private var process: Process?
    private var oatcakesEnd: FileHandle?
    private var running: (model: String, context: Int, chat: LocalChat)?
    /// The job that has the model now. Nil: nobody, and nobody's waiting either.
    private var holder: ModelJob?
    /// The jobs waiting their turn, in the order they'll have it.
    private var queue: [(id: UUID, job: ModelJob, turn: CheckedContinuation<Void, Error>)] = []
    /// Servers asked to stop that may not have gone yet, by process group, with when they'll have
    /// been made to: the next isn't started until they have, so two models are never in memory at once.
    private var stopping: [(group: pid_t, by: Date)] = []
    private var lastUsed = Date()
    /// Where in the log the words of the server started last begin (keepLog).
    private var logFrom: UInt64 = 0

    /// llama.cpp's server: inside Oatcake.app, or (for a development copy that has none) in the folder OATCAKE_LLAMA_DIR names.
    public static var binary: URL? {
        serverFolders(inside: Bundle.main.resourceURL, named: ProcessInfo.processInfo.environment["OATCAKE_LLAMA_DIR"], certificateSigned: certificateSigned)
            .map { $0.appendingPathComponent("llama-server") }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /**
     * Where llama.cpp's server is looked for, in order. The one inside this copy first, whenever
     * there is one. A folder named from outside is only for a development copy built without, and
     * only a copy signed ad hoc is one: a copy signed with a certificate (a release, or a local
     * build with the release certificate) starts the server its own signature covers or none, so
     * taking that server out of it doesn't send it to another.
     */
    static func serverFolders(inside resources: URL?, named: String?, certificateSigned: Bool) -> [URL] {
        let inside = resources?.appendingPathComponent("llama", isDirectory: true)
        let outside = certificateSigned ? nil : named.map { URL(fileURLWithPath: $0, isDirectory: true) }
        return [inside, outside].compactMap { $0 }
    }

    /// Whether the copy that's running is signed with a certificate. Worked out once: it can't change while running.
    static let certificateSigned: Bool = {
        var me: SecCode?, onDisk: SecStaticCode?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me, SecCodeCopyStaticCode(me, [], &onDisk) == errSecSuccess, let onDisk else { return true }
        return signedWithCertificate(onDisk)
    }()

    /// Whether a program is signed with a certificate, as against ad hoc (what `swift build` and a
    /// bundle made without the release certificate are). One whose signature can't be read counts
    /// as signed with one, which is the stricter answer.
    static func signedWithCertificate(_ code: SecStaticCode) -> Bool {
        var signing: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &signing) == errSecSuccess,
              let flags = (signing as? [String: Any])?[kSecCodeInfoFlags as String] as? UInt32 else { return true }
        return !SecCodeSignatureFlags(rawValue: flags).contains(.adhoc)
    }

    /// Where the note of its process ID and its log go, and where the models' files are: Oatcake's
    /// own folders (and Ollama's), except in tests. `name` tells this server's note and log from
    /// the other's.
    private let name: String
    private let pidFile: URL
    public let log: URL
    private let data: URL
    private let models: URL
    private let ollama: OllamaModels

    /// In tests, what's started in place of llama.cpp's server for a model and window: a program,
    /// left running until it's stopped, and the chat that a stand-in for the model answers.
    typealias StandIn = @Sendable (_ model: LocalModel, _ context: Int) -> (program: URL, arguments: [String], chat: LocalChat)
    private let standIn: StandIn?
    /// In tests that start the real server, where it is: the test runner is no copy of Oatcake and
    /// has none inside it, and is signed with a certificate, so `binary` finds it none. Nothing
    /// outside this module can name one.
    private let program: URL?

    public init(data: URL = Paths.data, models: URL = LocalModels.directory, ollama: OllamaModels = .shared, name: String = "model-server") {
        self.init(data: data, models: models, ollama: ollama, standIn: nil, name: name)
    }

    init(data: URL, models: URL = LocalModels.directory, ollama: OllamaModels = .shared, standIn: StandIn?, program: URL? = nil, name: String = "model-server") {
        self.data = data
        self.name = name
        pidFile = Self.pidFile(in: data, name: name)
        log = data.appendingPathComponent("\(name).log")
        self.models = models
        self.ollama = ollama
        self.standIn = standIn
        self.program = program
    }

    private static func pidFile(in data: URL, name: String) -> URL { data.appendingPathComponent("\(name).pid") }

    /// The model, loaded with room for at least `context` tokens, for `job` alone until `release()`,
    /// which has to follow once this has returned. It waits for the job's turn first. `loading` is
    /// told when it has to be started (or started again, with a bigger window) first, which takes a
    /// while, so whatever is waiting can say so.
    func lease(_ model: LocalModel, context: Int, job: ModelJob = ModelJob(), loading: @Sendable () -> Void = {}) async throws -> LocalChat {
        try await turn(for: job)
        do {
            lastUsed = Date()
            if let running, running.model == model.id, model.serves(running: running.context, needed: context), process?.isRunning == true {
                return running.chat
            }
            if let process, !process.isRunning {
                logFailure(.models, "Running a model's server: it had stopped by itself", exitStatus(process.terminationStatus), once: name == Self.embeddingName)
            }
            loading()
            return try await start(model, context: context)
        } catch {
            // Search by meaning's is asked for again every few seconds of a call, or minutes.
            logFailure(.models, "Starting a model's server", error, once: name == Self.embeddingName)
            // It couldn't be started: the next job has its turn, and may be luckier.
            release()
            throw error
        }
    }

    /// The job that has the model is done with it: the next one waiting has it.
    func release() {
        lastUsed = Date()
        guard !queue.isEmpty else {
            holder = nil
            return
        }
        let next = queue.removeFirst()
        holder = next.job
        next.job.waiting(.over)
        for each in queue { each.job.waiting(.behind(next.job.doing)) }
        next.turn.resume()
    }

    /// Returns when it's `job`'s turn with the model: at once if nobody has it, or else once the jobs
    /// before it in the queue have had theirs. A job whose task is cancelled while it waits leaves
    /// the queue and throws.
    private func turn(for job: ModelJob) async throws {
        try Task.checkCancellation()
        guard holder != nil else {
            holder = job
            return
        }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (turn: CheckedContinuation<Void, Error>) in
                // After the other jobs that go first, if it's one; at the back if it isn't.
                let place = job.first ? queue.firstIndex { !$0.job.first } ?? queue.endIndex : queue.endIndex
                queue.insert((id, job, turn), at: place)
                job.waiting(.behind(holder?.doing))
            }
        } onCancel: {
            Task { await self.leave(id) }
        }
    }

    /// A job that has stopped waiting goes from the queue. One whose turn came first has the model,
    /// and gives it back when its work notices it was cancelled.
    private func leave(_ id: UUID) {
        guard let i = queue.firstIndex(where: { $0.id == id }) else { return }
        let gone = queue.remove(at: i)
        gone.job.waiting(.over)
        gone.turn.resume(throwing: CancellationError())
    }

    /// Stops the server there is, this copy's or one left behind, and returns once this copy's has gone.
    private func makeWay() async throws {
        stop()
        Self.stopLeftover(in: data, name: name)
        await untilStoppedHaveGone()
        try Task.checkCancellation()
    }

    private func start(_ model: LocalModel, context: Int) async throws -> LocalChat {
        if let standIn {
            try await makeWay()
            let stand = standIn(model, context)
            try launch(stand.program, stand.arguments, environment: ShellEnvironment.childEnvironment())
            running = (model.id, context, stand.chat)
            return stand.chat
        }
        guard let binary = program ?? Self.binary else {
            throw OatcakeError("This copy of Oatcake was built without llama.cpp, which runs the language model. Build it with Scripts/bundle.sh.")
        }
        // Only now: a copy with no server to start (one straight from `swift build`) would otherwise
        // stop the one another copy has running, which it finds by the note in the data folder.
        try await makeWay()
        // Only the server inside Oatcake.app is covered by its signature: one named by
        // OATCAKE_LLAMA_DIR is a development copy's own. A copy signed with a certificate is checked
        // whatever its folder is called: it's the signature that makes it Oatcake, not the name.
        let app = Bundle.main.bundleURL
        if program == nil, Self.certificateSigned || (app.pathExtension == "app" && binary.path.hasPrefix(app.path + "/")) {
            try await offTaskThreads { Result { try Self.checkSealed(app) } }.get()
        }
        let file: URL
        if LocalModels.isDownloaded(model, in: models) {
            let models = models
            try await offTaskThreads(stoppable: { try LocalModels.verify(model, in: models, stopped: $0) })
            file = LocalModels.file(model, in: models)
        } else {
            file = try await ollama.fileForStartup(model)
        }
        try Task.checkCancellation()

        let port = try Self.freePort()
        let key = UUID().uuidString
        // The key goes in its environment: a command line can be read by every account on the Mac.
        let server = try launch(binary, Self.arguments(model, file: file, port: port, context: context),
                                environment: ShellEnvironment.childEnvironment().merging(["LLAMA_API_KEY": key]) { $1 })

        let chat = LocalChat(baseUrl: "http://127.0.0.1:\(port)/v1", model: model.id, key: key, sampling: (model.thinking, model.direct))
        // Loading takes a few seconds, longer the first time after a restart.
        for _ in 0..<480 {
            guard server.isRunning else {
                let tail = said().trimmed.suffix(400)
                process = nil
                throw OatcakeError("The language model couldn’t start. \(tail.isEmpty ? "" : "llama.cpp said: …\(tail)")", cause: exitStatus(server.terminationStatus))
            }
            // Another program that took the port in the moment after freePort() gave it up answers
            // too, even before llama.cpp has tried for it. So the answer counts only once llama.cpp
            // has said in its log that it's listening there, which it does once it holds the port.
            // One that couldn't take it stops instead, and the guard above says so.
            if await chat.isReady(), server.isRunning,
               Self.saysListening(said(), port: port) {
                running = (model.id, context, chat)
                return chat
            }
            do {
                try await Task.sleep(for: .milliseconds(250))
            } catch {
                stop()
                throw error
            }
        }
        stop()
        throw OatcakeError("The language model took too long to start.")
    }

    /// The most kept in the log of what the servers before one said, when it's started: the end of it.
    static let logKept = 256 * 1024

    /**
     * Makes the log ready for a server about to start, and says where in it that server's own words
     * will begin. What the servers before said is kept, cut to its last `bytes` (from the start of a
     * line) when there's more, with a line after it saying when this one started. The log is as long
     * as that and what one server says, however often the server is started.
     */
    static func keepLog(_ log: URL, atMost bytes: Int = logKept, now: Date = Date()) -> UInt64 {
        var kept = (try? Data(contentsOf: log)) ?? Data()
        if kept.count > bytes {
            kept = Data(kept.suffix(bytes))
            // From the start of a line, not the middle of one.
            if let newline = kept.firstIndex(of: UInt8(ascii: "\n")) { kept = Data(kept[(newline + 1)...]) }
        }
        if !kept.isEmpty {
            if kept.last != UInt8(ascii: "\n") { kept.append(UInt8(ascii: "\n")) }
            kept.append(Data("--- Oatcake started the server again, \(isoString(now)) ---\n".utf8))
        }
        FileManager.default.createFile(atPath: log.path, contents: kept)
        return UInt64(kept.count)
    }

    /// What the server started last has said in the log so far (not the servers before it).
    private func said() -> String {
        guard let handle = try? FileHandle(forReadingFrom: log) else { return "" }
        defer { try? handle.close() }
        try? handle.seek(toOffset: logFrom)
        return String(decoding: (try? handle.readToEnd()) ?? Data(), as: UTF8.self)
    }

    /// Starts the server's program under the watcher, with what it says going in the log, to be
    /// quoted if it doesn't start. Oatcake keeps the other end of the watcher's pipe until it stops it.
    @discardableResult
    private func launch(_ program: URL, _ arguments: [String], environment: [String: String]) throws -> Process {
        // As starting it straight away would say: the shell would start, and only then find nothing to run.
        guard FileManager.default.isExecutableFile(atPath: program.path) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: program.path])
        }
        // What servers before it said stays in the log, its end at least: why the last one stopped, or
        // a request to it failed, is still there to read after the next has started.
        logFrom = Self.keepLog(log)
        let server = Process()
        server.executableURL = URL(fileURLWithPath: "/bin/sh")
        server.arguments = ["-c", Self.watcher, "model-server", pidFile.path, program.path] + arguments
        server.environment = environment
        let pipe = Pipe()
        // Nothing else Oatcake starts may have a copy of its end, or the pipe would stay open after
        // Oatcake had gone. Foundation passes a program it starts none but its standard three; this
        // is for anything that might start one some other way.
        _ = fcntl(pipe.fileHandleForWriting.fileDescriptor, F_SETFD, FD_CLOEXEC)
        server.standardInput = pipe
        let output = try? FileHandle(forWritingTo: log)
        _ = try? output?.seekToEnd()
        server.standardOutput = output ?? FileHandle.nullDevice
        server.standardError = output ?? FileHandle.nullDevice
        try server.run()
        process = server
        oatcakesEnd = pipe.fileHandleForWriting
        return server
    }

    /**
     * What llama.cpp's server runs under: a shell (macOS's own sh) that starts it, notes its process
     * ID for the clean-up at the next launch (stopLeftover), and stops it when Oatcake goes, however
     * Oatcake goes. llama.cpp can't watch for that itself. Oatcake holds the only other end of a pipe
     * on the shell's standard input, so when Oatcake ends, even by a crash or Force Quit, the system
     * closes it and the read below returns: the server is asked to stop, then made to 5 seconds later,
     * as stopWithWhatItStarted would. Only the server is signalled, by the number of the shell's own
     * child, and the watch is stopped the moment the server ends, so it isn't left to signal a number
     * the system may give to something else; the note of its process ID goes too, so stopLeftover
     * doesn't signal that number either. When the server ends by itself, so does the shell,
     * which is how Oatcake sees it end. Nothing else holds the pipe: the server, and anything it
     * starts, aren't given it. Asked to stop while it's starting the server or the watch (stop(),
     * just after a start), it notes it and passes it on once both are under way: a signal to the
     * group in the moment the shell starts one can miss it, which left about one stand-in server in
     * 300 running when they were stopped within a few milliseconds of starting, and none since.
     * Its arguments: the file for the process ID, then the server and its own.
     */
    static let watcher = """
        pidfile=$1
        shift
        trap 'asked=1' TERM
        exec 3<&0 </dev/null
        "$@" 3<&- &
        server=$!
        echo "$server" > "$pidfile"
        { read -r gone <&3; kill -TERM "$server"; /bin/sleep 5; kill -KILL "$server"; } 2>/dev/null &
        watch=$!
        exec 3<&-
        trap - TERM
        [ -z "$asked" ] || kill -TERM "$server"
        wait "$server"
        status=$?
        kill "$watch" 2>/dev/null
        /bin/rm -f "$pidfile"
        exit "$status"
        """

    /// Closes Oatcake's end of the watcher's pipe, as the system does when Oatcake goes (which a
    /// test does with this): its server is stopped.
    func closeOatcakesEnd() {
        try? oatcakesEnd?.close()
        oatcakesEnd = nil
    }

    /// What llama.cpp's server is started with, for one model and window.
    static func arguments(_ model: LocalModel, file: URL, port: Int, context: Int) -> [String] {
        if model.id == LocalModels.embedding.id {
            // Search by meaning's model gives each text its numbers rather than a reply. It reads a
            // text whole in one step, so the step (-ub) holds as many tokens as the window. One slot,
            // as for the language model: one request at a time, a few texts in each.
            return ["-m", file.path, "--host", "127.0.0.1", "--port", String(port), "--embedding",
                    "-c", String(context), "-b", String(context), "-ub", String(context), "-ngl", "99", "--no-webui", "-np", "1",
                    "--timeout", "600", "--cache-ram", "0"]
        }
        var arguments = ["-m", file.path, "--host", "127.0.0.1", "--port", String(port),
                         "-c", String(context), "-ngl", "99", "-fa", "on", "--no-context-shift", "--no-webui", "--jinja", "-np", "1",
                         // A long call on a slow Mac can take longer to write up than llama.cpp's ten minutes.
                         "--timeout", "3600",
                         // No copies of earlier prompts in memory. llama.cpp keeps up to 8 GB of them, which
                         // the memory a model is given room for doesn't count: 2.7 to 7.2 GB more once a second
                         // hour-long call is written up. Oatcake seldom goes back to an earlier prompt (a
                         // summary written again after something else reads its transcript again). The
                         // prompt the server holds is still reused, so the to-dos after a summary don't
                         // read the transcript again.
                         "--cache-ram", "0"]
        if model.stretch(context) > 1 {
            arguments += ["--rope-scaling", "yarn", "--rope-scale", String(model.stretch(context)), "--yarn-orig-ctx", String(model.nativeContext)]
        }
        // Its multi-token prediction layer, kept beside its first file, drafts tokens for it to check.
        if let mtp = model.mtp {
            arguments += ["--spec-type", "draft-mtp", "--spec-draft-model", file.deletingLastPathComponent().appendingPathComponent(mtp.name).path]
        }
        return arguments
    }

    /// Stops the server now, whatever it's doing: at quit, when its model is removed, after a while
    /// with nothing to do, and before it's started again. It's asked to stop, with anything it
    /// started, and made to a little later (stopWithWhatItStarted); the next isn't started until it has gone.
    public func stop() {
        // Only while the watcher is running: once it has ended by itself, its number, which is its
        // group's, may be the system's to give to another program.
        if let process, process.isRunning {
            // The watcher, the server and anything else of theirs, which are its process group.
            stopWithWhatItStarted(process)
            stopping.append((process.processIdentifier, Date().addingTimeInterval(madeToStopAfter + 2)))
        }
        closeOatcakesEnd()
        process = nil
        running = nil
        try? FileManager.default.removeItem(at: pidFile)
    }

    /// Returns once the servers asked to stop have gone: nothing is left of each one's process group.
    /// Or once each has had the time stopWithWhatItStarted gives it, and a moment for its outright
    /// stop to take: something the system can't stop even then isn't waited for for ever. Sooner
    /// if the task waiting is cancelled.
    private func untilStoppedHaveGone() async {
        while let first = stopping.first {
            if !groupIsRunning(first.group) || Date() > first.by {
                stopping.removeFirst()
                continue
            }
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
        }
    }

    /// Frees the model's memory when nothing has used it for a while.
    public func stopIfIdle(for seconds: TimeInterval) {
        if process != nil, holder == nil, Date().timeIntervalSince(lastUsed) > seconds { stop() }
    }

    public var isRunning: Bool { process?.isRunning == true }

    /// Stops the server by the note of its process ID: at quit (nothing can be awaited then), and
    /// for one left behind by a copy of Oatcake that didn't get to stop it, should its watcher not
    /// have stopped it either.
    public nonisolated static func stopLeftover(in data: URL = Paths.data, name: String = "model-server") {
        let file = pidFile(in: data, name: name)
        if let pid = runningPid(in: file, program: "llama-server") { kill(pid, SIGTERM) }
        try? FileManager.default.removeItem(at: file)
    }

    /**
     * Checks that Oatcake.app's own signature still covers everything in it. llama.cpp's server may
     * load any library beside it (Resources/Llama.entitlements), so it isn't started when a file in
     * the app has been changed, added or taken away. The app on the disk also has to be the copy
     * that's running: one changed and then signed again (by anyone, ad hoc) is whole, but isn't
     * Oatcake. It's checked before every start; a file changed in the moment between the check and
     * the start isn't caught.
     */
    static func checkSealed(_ app: URL) throws {
        var me: SecCode?, code: SecStaticCode?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me, SecCodeCheckValidity(me, [], nil) == errSecSuccess,
              SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckNestedCode | kSecCSStrictValidate), nil) == errSecSuccess else {
            throw OatcakeError("Oatcake.app isn’t as it was built (something in it has been changed, added or taken away), so the language model wasn’t started. Quit Oatcake and open it again; if this comes back, install Oatcake again.")
        }
    }

    /**
     * Whether llama.cpp's log says it's listening on this Mac's own address at `port`. At the pinned
     * build (Scripts/bundle.sh) that's "srv  server_on_li: listening on http://127.0.0.1:54321",
     * written by server_on_listening in tools/server/server.cpp once the port is bound and the model
     * loaded. A new build of llama.cpp needs this checking again: if the words change, the model
     * never counts as started.
     */
    static func saysListening(_ log: String, port: Int) -> Bool {
        log.range(of: #"listening on http://127\.0\.0\.1:\#(port)(?!\d)"#, options: .regularExpression) != nil
    }

    /// A port nobody is listening on, from the system.
    private static func freePort() throws -> Int {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw OatcakeError("Couldn’t find a free port for the language model.") }
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, length) } }
        let named = withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) } }
        guard bound == 0, named == 0 else { throw OatcakeError("Couldn’t find a free port for the language model.") }
        return Int(UInt16(bigEndian: address.sin_port))
    }
}
