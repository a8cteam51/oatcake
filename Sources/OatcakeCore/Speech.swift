// The speech models: FluidAudio's Core ML builds of Silero (finds speech), Parakeet, Bark,
// SenseVoice or Nemotron (speech to text), a small second Parakeet that listens for your jargon, and
// pyannote + WeSpeaker (who spoke when, and voice fingerprints).
// They run on the Mac, mostly on the Neural Engine, and download from Hugging Face on first use:
// nothing else goes over the network.

import FluidAudio
import Foundation

public enum SpeechModels {
    /// What decodes the speech: a Parakeet-family model (Parakeet itself, or Bark, a retraining of
    /// it), which gives each word's time, SenseVoice, which gives the text alone, or Nemotron, which
    /// gives each word's time and is told which language to expect.
    enum Decoder: Sendable, Equatable {
        case parakeet(AsrModelVersion)
        case senseVoice
        case nemotron
    }

    public struct AsrChoice: Sendable {
        public let key: String
        public let title: String
        public let detail: String
        let decoder: Decoder
        /// The languages to choose between for this model (Config.asrLanguage); none for a model
        /// that works the language out by itself or has only one.
        public var languages: [Language] { decoder == .nemotron ? SpeechModels.languages : [] }
    }

    /// A language Nemotron is told to expect.
    public struct Language: Sendable, Equatable {
        /// What config.json holds.
        public let key: String
        public let title: String
        /// The model's own name for it (a key of its metadata.json's `prompt_dictionary`).
        let code: String
    }

    /**
     * The languages offered for Nemotron: the two asked for that no other model here covers (#188).
     * Always one of these, never the model's "auto": left to guess, it began about one Hindi clip in
     * fifteen with words in another script, and it only names the language it heard after a
     * sentence has ended (docs/models.md).
     */
    public static let languages = [
        Language(key: "ar", title: "Arabic", code: "ar-AR"),
        Language(key: "hi", title: "Hindi", code: "hi-IN"),
    ]
    public static let defaultLanguage = "ar"

    /// A config value. One this version doesn't know (from a newer version, say) is the first.
    public static func language(_ key: String) -> Language {
        languages.first { $0.key == key } ?? languages[0]
    }

    /// The transcription models Settings offers.
    public static let asr: [AsrChoice] = [
        AsrChoice(key: "parakeet-en", title: "Parakeet English", detail: "English only. The most accurate for English calls.",
                  decoder: .parakeet(.v2)),
        AsrChoice(key: "bark-en", title: "Bark English",
                  detail: "English only. A retraining of Parakeet for conversation that leaves out “um”, false starts and repeated words. About 420 MB more to download.",
                  decoder: .parakeet(.bark3Clean)),
        AsrChoice(key: "parakeet-multilingual", title: "Parakeet — 25 European languages",
                  detail: "Detects the language of each call.", decoder: .parakeet(.ultra)),
        AsrChoice(key: "sensevoice", title: "SenseVoice — Chinese, Cantonese, Japanese, Korean and English",
                  detail: "Detects the language of each line. Each stretch of speech goes to one voice, so a quick back-and-forth is split less finely. About 460 MB more to download.",
                  decoder: .senseVoice),
        AsrChoice(key: "nemotron", title: "Nemotron — Arabic or Hindi",
                  detail: "For calls in one of the two, which you choose. It makes more mistakes than Parakeet does with English, and writes little punctuation. About 670 MB more to download.",
                  decoder: .nemotron),
    ]
    public static let defaultAsr = "parakeet-en"

    /// A config value, including the Electron version's names for the same choices. One it doesn't
    /// know (from a newer version, say) is the default.
    public static func asrChoice(_ key: String) -> AsrChoice {
        let key = key == "parakeet-tdt-v3" ? "parakeet-multilingual" : key
        return asr.first { $0.key == key } ?? asr[0]
    }

    static let root = Paths.models.appendingPathComponent("FluidAudio", isDirectory: true)
    static func asrDirectory(_ version: AsrModelVersion) -> URL {
        root.appendingPathComponent(AsrModels.defaultCacheDirectory(for: version).lastPathComponent, isDirectory: true)
    }
    /// SenseVoice's files, in Oatcake's models folder rather than FluidAudio's own.
    static let senseVoiceDirectory = root.appendingPathComponent(Repo.senseVoiceSmall.folderName, isDirectory: true)
    /// Nemotron's files, in Oatcake's models folder too. Its repository holds eight builds: this is
    /// the one with every language's letters (the other is Latin script only), hearing 2.24 seconds
    /// at a time, which its makers recommend and the 12 December check measured (#188).
    static let nemotronDirectory = root.appendingPathComponent(Repo.nemotronMultilingual.folderName, isDirectory: true)
    static let nemotronChunkMs = 2240
    static let nemotronBuild = nemotronDirectory.appendingPathComponent("multilingual/\(nemotronChunkMs)ms", isDirectory: true)
    static let diarizerDirectory = root.appendingPathComponent("speaker-diarization-coreml", isDirectory: true)
    /// The model that listens for jargon (about 100 MB), fetched the first time there's jargon to listen for.
    static let jargonDirectory = root.appendingPathComponent(CtcModels.defaultCacheDirectory(for: .ctc110m).lastPathComponent, isDirectory: true)

    /// Whether anything still has to be downloaded for this transcription model, with this jargon.
    public static func needsDownload(_ key: String, jargon: [String] = []) -> Bool {
        let speech = switch asrChoice(key).decoder {
        case .parakeet(let version): AsrModels.modelsExist(at: asrDirectory(version), version: version)
        case .senseVoice: SenseVoiceModels.modelsExist(at: senseVoiceDirectory)
        case .nemotron: nemotronModelsExist(at: nemotronBuild)
        }
        return !speech || !sharedModelsExist(in: root)
            || hearsJargon(key, jargon) && !CtcModels.modelsExist(at: jargonDirectory)
    }

    /// The files a Core ML model can't be opened without. Each is only there under its own name once it
    /// has all arrived (FluidAudio downloads to a name beside it).
    private static func files(of model: String) -> [String] { ["coremldata.bin", "model.mil", "weights/weight.bin"].map { "\(model)/\($0)" } }

    /// Whether the whole of the models every call needs is in `root`: the one that finds speech, and
    /// those that tell voices apart, which FluidAudio keeps in a folder of theirs inside the one it's
    /// given. Their folders alone aren't enough: a load that failed leaves them empty.
    static func sharedModelsExist(in root: URL) -> Bool {
        let speech = "Models/\(Repo.vad.folderName)/"
        let voices = "\(diarizerDirectory.lastPathComponent)/\(Repo.diarizer.folderName)/"
        return (ModelNames.VAD.requiredModels.map { speech + $0 } + ModelNames.OfflineDiarizer.requiredModels.map { voices + $0 })
            .flatMap { $0.hasSuffix(".mlmodelc") ? files(of: $0) : [$0] }
            .allSatisfy { FileManager.default.exists(root.appendingPathComponent($0)) }
    }

    /// The jargon to listen for: each term once, however its capitals were typed. Not one of fewer
    /// than three letters, which FluidAudio leaves alone (too like "or", "is" and the rest).
    static func spokenJargon(_ jargon: [String]) -> [String] {
        var seen = Set<String>()
        return jargon.map(\.trimmed).filter { $0.count >= 3 && seen.insert($0.lowercased()).inserted }
    }

    /**
     * Whether the transcript itself can be made to spell this jargon. Only with a Parakeet-family
     * model: the second model checks a word against the moment it was said, and SenseVoice doesn't
     * say when each word was.
     */
    static func hearsJargon(_ key: String, _ jargon: [String]) -> Bool {
        if case .parakeet = asrChoice(key).decoder { return !spokenJargon(jargon).isEmpty }
        return false
    }

    /**
     * The model files come from these exact Hugging Face commits, so a change to a model repo can't
     * change what Oatcake runs. FluidAudio pins the diarisation models itself. Moving to a newer
     * model means updating a commit here (and checking the results), like updating a dependency.
     */
    static let pinnedRevisions = [
        "FluidInference/parakeet-tdt-0.6b-v2-coreml": "ee09c569f73759e6d44c9bd16766f477b2b36d39",
        "FluidInference/parakeet-ultra-coreml": "95eaa59a39d4394f047a4dc5cce480388a60d1b6",
        "FluidInference/bark-3.0-coreml": "73b0c0da665d29ea0332e9f0d32da8e26a4cdb38",
        "FluidInference/sensevoice-small-coreml": "74bdbe74b2258f25b5400db72f6cbfbef7c74ded",
        "FluidInference/Nemotron-3.5-ASR-Streaming-Multilingual-0.6b-CoreML": "a70b9d1c33594f1f4cf3f4eca9b4a0a8f44a9f59",
        "FluidInference/silero-vad-coreml": "b419383c55c110e2c9271fa6ee0ea83d03c70d96",
        "FluidInference/parakeet-ctc-110m-coreml": "accdafd8cf8a2ff1cabe3c11e54416b405d409aa",
    ]

    /**
     * Has FluidAudio fetch the speech models from Hugging Face, at the commits above, whatever this
     * process was started with. Left to itself it takes another address from `REGISTRY_URL` or
     * `MODEL_REGISTRY_URL`: names other tools use too, and one set in a shell profile reaches Oatcake
     * when it's opened from Terminal. The models would then come from that address, checked only
     * against that address's own list of files. An address given here comes before either.
     */
    static func pinSources() {
        ModelRegistry.baseURL = source
        ModelRegistry.revisionOverrides = pinnedRevisions
    }

    static let source = "https://huggingface.co"

    /// `language`: the one Nemotron is told to expect (Config.asrLanguage); the other models don't ask.
    /// `jargon`: names and terms the transcript should spell as written (Config.jargon).
    static func loadTranscriber(_ key: String, language: String = defaultLanguage, jargon: [String] = []) async throws -> Transcriber {
        pinSources()
        let vad = try await VadManager(config: .default, modelDirectory: root)
        switch asrChoice(key).decoder {
        case .parakeet(let version):
            let models = try await AsrModels.downloadAndLoad(to: asrDirectory(version), version: version)
            let asr = AsrManager(config: .default)
            try await asr.loadModels(models)
            guard hearsJargon(key, jargon) else { return Transcriber(vad: vad, decoder: .parakeet(asr)) }
            // Jargon is an extra: if its model can't be fetched or opened (offline, say), the call is
            // still transcribed, without it, and the transcriber says so. Being stopped isn't that.
            let listener: VocabularyBoostingSession?
            do {
                listener = try await loadJargon(spokenJargon(jargon))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                listener = nil
            }
            return Transcriber(vad: vad, decoder: .parakeet(asr), jargon: listener, jargonMissed: listener == nil)
        case .senseVoice:
            // The fp16 encoder, on the Neural Engine (FluidAudio's default). Downloaded the way its
            // own loader does it, but into Oatcake's folder.
            let directory = senseVoiceDirectory
            let models = try await ModelHub.loadWithRecovery(
                .senseVoiceSmall, directory: root,
                requiredFiles: [ModelNames.SenseVoice.preprocessorFile, ModelNames.SenseVoice.encoderFile, ModelNames.SenseVoice.vocabularyFile],
                variant: SenseVoiceEncoderPrecision.fp16.rawValue
            ) { try SenseVoiceModels.load(from: directory) }
            // "withitn": punctuation, and numbers written as numbers. FluidAudio's default leaves both out.
            return Transcriber(vad: vad, decoder: .senseVoice(SenseVoiceManager(models: models, textNorm: 14)))
        case .nemotron:
            return Transcriber(vad: vad, decoder: .nemotron(try await loadNemotron(self.language(language))))
        }
    }

    /// The files of Nemotron's build that Oatcake opens: the encoder the older Neural Engines can
    /// run (FluidAudio 0.18.4 fetches it in place of the build's own), the decoder, and its word list.
    static let nemotronFiles: [String] = {
        let names = ModelNames.NemotronMultilingualStreaming.self
        let models = [names.encoderV2File, names.decoderFile, names.jointFile, "decoder_joint.mlmodelc"]
        return [names.metadata, names.tokenizer] + models.flatMap(files)
    }()

    /// Whether the whole of Nemotron's build is in `directory`. A file is only there under its own
    /// name once it has all arrived (FluidAudio downloads to a name beside it).
    static func nemotronModelsExist(at directory: URL) -> Bool {
        nemotronFiles.allSatisfy { FileManager.default.exists(directory.appendingPathComponent($0)) }
    }

    /**
     * Nemotron, downloaded if need be and told its language. FluidAudio's own downloader takes the
     * build's metadata.json being there for all of it being there, and the files arrive several at a
     * time, so a download that stopped part-way would never be finished: the metadata is removed
     * while anything is missing, and the download carries on from the files that are there.
     */
    private static func loadNemotron(_ language: Language) async throws -> StreamingNemotronMultilingualAsrManager {
        if !nemotronModelsExist(at: nemotronBuild) {
            try? FileManager.default.removeItem(at: nemotronBuild.appendingPathComponent(ModelNames.NemotronMultilingualStreaming.metadata))
        }
        let directory = try await StreamingNemotronMultilingualAsrManager.downloadVariant(languageCode: language.code, chunkMs: nemotronChunkMs, to: root)
        let manager = StreamingNemotronMultilingualAsrManager()
        try await manager.loadModels(from: directory)
        // FluidAudio falls back to "auto" for a language the model's own list doesn't have. Never that.
        guard nemotronKnows(language, await manager.config) else {
            throw OatcakeError("The Nemotron model on this Mac doesn’t list \(language.title) (\(language.code)) among its languages.")
        }
        await manager.setLanguage(language.code)
        return manager
    }

    /// Whether the model that was loaded has this language as one of its own, apart from "auto".
    static func nemotronKnows(_ language: Language, _ config: NemotronMultilingualStreamingConfig) -> Bool {
        config.promptDictionary[language.code].map { $0 != config.defaultPromptId } ?? false
    }

    /**
     * What listens for jargon: a second, small Parakeet (FluidAudio's vocabulary boosting) that
     * scores how well each term fits the sound where a similar-looking word was written, and puts
     * the term there when it fits better.
     *
     * FluidAudio's own thresholds, as measured on 216 made-up sentences (#203), but never its
     * "spotter rescue" pass, which it turns on by itself for ten terms or fewer: that pass put terms
     * where nothing like them was said (56 times in 120 ordinary sentences), and the size of most
     * people's lists is exactly where it runs.
     */
    private static func loadJargon(_ terms: [String]) async throws -> VocabularyBoostingSession {
        let models = try await CtcModels.downloadAndLoad(to: jargonDirectory, variant: .ctc110m)
        return try await VocabularyBoostingSession(
            vocabulary: CustomVocabularyContext(terms: terms.map { CustomVocabularyTerm(text: $0) }),
            ctcModels: models, config: VocabularyRescorer.Config(spotterRescueEnabled: false))
    }

    /// `live`: for fingerprints of the live transcript's lines, a line or two at a time. A batch of one
    /// keeps the memory they take while it works down to a few MB, where the default 32 at a time
    /// went up by hundreds.
    static func loadDiarizer(live: Bool = false) async throws -> OfflineDiarizerManager {
        pinSources()
        var config = OfflineDiarizerConfig()
        // One speaker at a time, so every word of the transcript gets exactly one.
        config.postProcessing.exclusiveSegments = true
        if live {
            config.embedding.batchSize = 1
            config.segmentation.batchSize = 1
        }
        let manager = OfflineDiarizerManager(config: config)
        try await manager.prepareModels(directory: diarizerDirectory)
        return manager
    }

    /**
     * Fetches everything a call will need for this transcription model, with this jargon, for
     * Settings › Models' Download now: by loading them as a call's analysis does, so what's fetched is
     * exactly what it looks for, and a damaged file shows up now rather than after a call. No
     * progress: FluidAudio's counts files, not bytes, so it sat at 0% for minutes while the
     * transcription model came, then at 100% while the rest came and loaded.
     */
    public static func fetch(_ key: String, language: String = defaultLanguage, jargon: [String] = []) async throws {
        _ = try await loadTranscriber(key, language: language, jargon: jargon)
        _ = try await loadDiarizer()
    }

    /// How much this transcription model's files take on disk, with what every model shares (finding
    /// speech and telling voices apart): what Settings says is on this Mac.
    public static func sizeOnDisk(_ key: String) -> Int64 {
        let speech = switch asrChoice(key).decoder {
        case .parakeet(let version): asrDirectory(version)
        case .senseVoice: senseVoiceDirectory
        case .nemotron: nemotronDirectory
        }
        return [speech, root.appendingPathComponent("Models/silero-vad"), diarizerDirectory].reduce(0) { $0 + bytes(in: $1) }
    }

    /**
     * How long the analysis helper goes on loading the speech models with nothing more of them
     * arriving, in seconds, before it's taken to be stuck: an hour. Core ML says nothing while it
     * works, so slow and stuck look the same, and a slow load must never be cut off. The first one
     * after a download or an update compiles the models for the Neural Engine: 16 seconds for Nemotron,
     * the largest, on an M5 Max (#188), and where the Neural Engine won't take a model it's done on the
     * CPU, which took up to 6 and a half minutes on an M2 Pro (FluidAudio #1141). The hour is nine
     * times that, for an older Mac with a call's live transcript loading them too. A download that's
     * slow doesn't run into it, as what arrives starts the hour again, and one that stalls is
     * FluidAudio's to end.
     */
    static let loadLimit: TimeInterval = 60 * 60

    /// How much of the speech models is on this Mac, with what has arrived of a file still on its way.
    static func bytesOnDisk() -> Int64 { bytes(in: root) }

    private static func bytes(in folder: URL) -> Int64 {
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in files {
            total += Int64((try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    /// The Electron version's sherpa-onnx models (about 700 MB), which nothing uses any more.
    public static func removeOldModels() {
        let old = [
            "sherpa-onnx-nemo-parakeet-unified-en-0.6b-int8-non-streaming",
            "sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8",
            "silero_vad.onnx",
            "sherpa-onnx-pyannote-segmentation-3-0",
            "3dspeaker_speech_campplus_sv_en_voxceleb_16k.onnx",
        ]
        for name in old { try? FileManager.default.removeItem(at: Paths.models.appendingPathComponent(name)) }
        for name in (try? FileManager.default.contentsOfDirectory(atPath: Paths.models.path)) ?? [] where name.hasSuffix(".part") {
            try? FileManager.default.removeItem(at: Paths.models.appendingPathComponent(name))
        }
    }
}

public struct Word: Sendable {
    public var text: String
    /// Seconds from the start of the track.
    public var start: Double
    public var end: Double
}

public struct Utterance: Sendable {
    public var start: Double
    public var end: Double
    public var text: String
    public var words: [Word]
}

/// Silero finds the stretches of speech (up to 14 s each), and the speech model decodes each one.
final class Transcriber {
    enum Decoder {
        case parakeet(AsrManager)
        case senseVoice(SenseVoiceManager)
        case nemotron(StreamingNemotronMultilingualAsrManager)
    }

    private let vad: VadManager
    private let decoder: Decoder
    /// Listens for your jargon in what Parakeet wrote. nil when there's none, or it isn't Parakeet.
    private let jargon: VocabularyBoostingSession?
    /// There was jargon to listen for, but the model for it couldn't be had: the transcript is made without.
    let jargonMissed: Bool

    init(vad: VadManager, decoder: Decoder, jargon: VocabularyBoostingSession? = nil, jargonMissed: Bool = false) {
        self.vad = vad
        self.decoder = decoder
        self.jargon = jargon
        self.jargonMissed = jargonMissed
    }

    /// Speech is cut into stretches at pauses, 14 s at most.
    private var segmentation: VadSegmentationConfig {
        var config = VadSegmentationConfig.default
        config.minSpeechDuration = 0.25
        config.minSilenceDuration = 0.4
        config.maxSpeechDuration = 14
        return config
    }

    /// Silero on one chunk of 4,096 samples, after what it heard of the chunk before (nil for the
    /// first). The streaming call runs the model on one chunk from the state given, as segmentSpeech
    /// does for each chunk in turn. Segmenting reads only the probability; the state goes on to the next chunk.
    private func hear(_ chunk: [Float], after before: VadResult?) async throws -> VadResult {
        let result = try await vad.processStreamingChunk(chunk, state: VadStreamState(modelState: before?.outputState ?? .initial()))
        return VadResult(probability: result.probability, isVoiceActive: result.probability >= VadConfig.default.defaultThreshold,
                         processingTime: 0, outputState: result.state.modelState)
    }

    /// Decodes a stretch of speech, `stretch` being its samples, from `start` to `end` seconds into the
    /// track; nil when the model hears no words in it.
    private func decode(_ stretch: [Float], from start: Double, to end: Double) async throws -> Utterance? {
        let minimum = ASRConstants.minimumRequiredSamples(forSampleRate: sampleRate)
        var chunk = stretch
        // Very short stretches are padded with silence up to the model's minimum.
        if chunk.count < minimum { chunk += [Float](repeating: 0, count: minimum - chunk.count) }
        let asr: AsrManager
        switch decoder {
        case .parakeet(let manager): asr = manager
        case .senseVoice(let manager):
            // Text alone, without each word's time: the stretch goes to one voice whole.
            let text = try await senseVoice(manager, chunk)
            return text.isEmpty ? nil : Utterance(start: start, end: end, text: text, words: [])
        case .nemotron(let manager):
            let heard = try await nemotron(manager, chunk)
            // A word can't have been said after the stretch ended, whenever the model wrote it.
            let words = heard.words.map { Word(text: $0.text, start: min(end, start + $0.start), end: min(end, start + $0.end)) }
            return heard.text.isEmpty ? nil : Utterance(start: start, end: end, text: heard.text, words: words)
        }
        var state = TdtDecoderState.make(decoderLayers: await asr.decoderLayerCount)
        let result = try await asr.transcribe(chunk, decoderState: &state)
        var text = result.text.trimmed
        guard !text.isEmpty else { return nil }
        var words = buildWordTimings(from: result.tokenTimings ?? []).map {
            Word(text: $0.word, start: start + $0.startTime, end: start + $0.endTime)
        }
        // The second model is only run on a stretch with a word near enough to a term to be one: most
        // stretches have none. It gives back the text alone, so the words keep their times by position.
        let timings = result.tokenTimings ?? []
        if let jargon, jargon.hasCTCRescoringCandidates(text: result.text, tokenTimings: timings),
           let heard = await jargon.rescore(text: result.text, tokenTimings: timings, audioSamples: chunk), heard.wasModified,
           !heard.text.trimmed.isEmpty {
            text = heard.text.trimmed
            words = respelled(words, as: text)
        }
        return Utterance(start: start, end: end, text: text, words: words)
    }

    /**
     * SenseVoice's text for a stretch of speech. Now and then it returns nothing for one, not even
     * the language it heard (a Japanese test sentence did, read by one voice of three), which is the
     * model failing rather than silence: the two halves are tried on their own, once.
     */
    private func senseVoice(_ manager: SenseVoiceManager, _ chunk: [Float], halved: Bool = false) async throws -> String {
        let result = try await manager.transcribeDetailed(audio: chunk)
        guard result.text.trimmed.isEmpty, result.language == nil, !halved, chunk.count >= 2 * sampleRate else { return result.text.trimmed }
        let half = chunk.count / 2
        let first = try await senseVoice(manager, Array(chunk[..<half]), halved: true)
        let second = try await senseVoice(manager, Array(chunk[half...]), halved: true)
        return [first, second].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /**
     * Nemotron's text and words for a stretch of speech. It's a streaming model, used here a stretch
     * at a time like the others: each stretch starts afresh (the language it was told stays), is
     * heard whole, and is finished, which is how it was measured (#188). The words' times are from
     * the start of the stretch, without the punctuation's (wordsWithMarksUntimed).
     */
    private func nemotron(_ manager: StreamingNemotronMultilingualAsrManager, _ chunk: [Float]) async throws -> (text: String, words: [Word]) {
        await manager.reset()
        _ = try await manager.process(samples: chunk)
        let heard = try await manager.finishWithTokenTimings()
        return (heard.text.trimmed, wordsWithMarksUntimed(heard.timings.map { TimedPiece(text: $0.token, start: $0.startTime, end: $0.endTime) }))
    }

    /**
     * A whole track, read from the mapped file as it's needed: voice detection a window at a time
     * (`detected`), then each stretch of speech it found. FluidAudio's segmentSpeech takes a track's
     * floats whole (230 MB an hour) and copies them again into chunks before it starts; read this way,
     * neither is made, and the same chunks are heard in the same order, so the same stretches are found.
     */
    func transcribe(_ track: PcmFile, progress: (Double) -> Void) async throws -> [Utterance] {
        guard track.count > 0 else { return [] }
        let heard = try await track.detected(hear)
        let segments = await vad.segmentSpeech(from: heard, totalSamples: track.count, config: segmentation)
        var utterances: [Utterance] = []
        for (i, segment) in segments.enumerated() {
            let stretch = await offTaskThreads { track.samples(segment.startTime, segment.endTime) }
            if let utterance = try await decode(stretch, from: segment.startTime, to: segment.endTime) { utterances.append(utterance) }
            if i % 10 == 0 { progress(Double(i) / Double(segments.count)) }
        }
        progress(1)
        return utterances
    }

    /**
     * For audio still being recorded: decodes the stretches of speech in `tail` that have finished (a
     * pause follows them) and says how many of its samples are dealt with. Speech still going at the
     * end is left for the next call, when more of it has arrived. Voice detection carries on from
     * where it got to in `tail`, which comes out as running it on the whole tail would.
     */
    func transcribeFinished(_ tail: inout TrackTail, last: Bool = false) async throws -> (utterances: [Utterance], consumed: Int) {
        let heard = try await tail.detected(hear)
        let samples = tail.samples
        let segments = await vad.segmentSpeech(from: heard, totalSamples: samples.count, config: segmentation)
        let (finished, consumed) = finishedSpeech(segments.map { ($0.startTime, $0.endTime) }, samples: samples.count, last: last)
        var utterances: [Utterance] = []
        for segment in segments.prefix(finished) {
            if let utterance = try await decode(Array(slice(samples, segment.startTime, segment.endTime)), from: segment.startTime, to: segment.endTime) {
                utterances.append(utterance)
            }
        }
        return (utterances, consumed)
    }
}

/**
 * The end of a track still being recorded that the live transcript hasn't finished with: the track's
 * samples from the first not yet dealt with, as far as they've been read, and what voice detection
 * made of them. Each look reads only what the recorder has written since the last; what it wrote
 * before never changes.
 *
 * Silero hears a chunk of 4,096 samples at a time, with what it heard of the chunks before, so going
 * through the tail from its start again would hear the chunks it has already heard just as before.
 * While someone is still talking the tail starts at the same sample look after look, so only the new
 * chunks are heard, and the last again as it fills. Once the start moves on (something was dealt
 * with), detection starts again from there, as it always has: carried on instead, it would hear the
 * same audio differently, and the lines would change. So in silence, where each look leaves the last
 * second for the next, that second is still heard twice.
 */
struct TrackTail {
    /// The track's samples before this one are dealt with.
    private(set) var start = 0
    /// The track's samples from `start`, as far as they've been read.
    private(set) var samples: [Float] = []
    /// What voice detection made of each whole chunk of `samples`, in order.
    private var heard: [VadResult] = []

    /// Has the first `count` samples from `start` in hand (as many as there are yet), reading only
    /// those it hasn't read before.
    mutating func read(_ file: URL, upTo count: Int) {
        // Never more than asked for, though the recorder says where it paused before writing past it.
        if samples.count > count {
            samples.removeLast(samples.count - count)
            heard.removeLast(heard.count - min(heard.count, count / VadManager.chunkSize))
        }
        guard samples.count < count else { return }
        samples += readPcm(file, fromSample: start + samples.count, count: count - samples.count)
    }

    /// What voice detection makes of each chunk of `samples`, going through them from the first:
    /// `hear` hears one chunk, after the result for the chunk before it (nil for the first).
    mutating func detected(_ hear: ([Float], VadResult?) async throws -> VadResult) async rethrows -> [VadResult] {
        let size = VadManager.chunkSize
        var results = heard
        for from in stride(from: heard.count * size, to: samples.count, by: size) {
            let result = try await hear(Array(samples[from..<min(from + size, samples.count)]), results.last)
            results.append(result)
            // A chunk still filling is heard again next time, with more in it.
            if from + size <= samples.count { heard.append(result) }
        }
        return results
    }

    /// The first `count` samples are dealt with: the tail starts after them, and so does voice detection.
    mutating func drop(_ count: Int) {
        guard count > 0 else { return }
        start += count
        samples.removeFirst(min(count, samples.count))
        heard = []
    }
}

/// What a result is kept with once the next chunk has heard it: segmenting reads only the probability.
private let heardAlready = VadState(hiddenState: [], cellState: [], context: [])

extension PcmFile {
    /**
     * What voice detection makes of the whole track, going through it from the first sample as
     * segmentSpeech goes through floats it's given, but read from the mapped file `window` chunks at a
     * time (16 s), on a thread of its own. A window is whole chunks, so every chunk is the one
     * segmentSpeech would hear, after the same chunk before it, and a short last chunk is short there
     * too. `hear` hears one chunk, after the result for the chunk before it (nil for the first).
     *
     * Each result keeps only its probability: the model's state (1.3 KB a chunk, 20 MB an hour of
     * track) is wanted only by the next chunk.
     */
    func detected(window: Int = 64, _ hear: ([Float], VadResult?) async throws -> VadResult) async rethrows -> [VadResult] {
        let size = VadManager.chunkSize
        var results: [VadResult] = []
        results.reserveCapacity((count + size - 1) / size)
        var before: VadResult?
        for first in stride(from: 0, to: count, by: window * size) {
            let samples = await offTaskThreads { self.samples(from: first, count: window * size) }
            for from in stride(from: 0, to: samples.count, by: size) {
                let result = try await hear(Array(samples[from..<min(from + size, samples.count)]), before)
                results.append(VadResult(probability: result.probability, isVoiceActive: result.isVoiceActive, processingTime: 0, outputState: heardAlready))
                before = result
            }
        }
        return results
    }
}

/**
 * A stretch's words after jargon has been put right in its text, each still with its time. The new
 * text is the old words with a run of them here and there swapped for a term ("a kismet" for
 * "Akismet", "Gravitor" for "Gravatar"): a word that's the same keeps its own time, and what was
 * put in takes the whole time of the run it replaced, as one word however many it's written as, so
 * it goes to one speaker.
 */
func respelled(_ words: [Word], as text: String) -> [Word] {
    let new = text.split(separator: " ").map(String.init)
    let changes = new.difference(from: words.map(\.text))
    guard !changes.isEmpty else { return words }
    var gone = Set<Int>(), added = Set<Int>()
    for change in changes {
        switch change {
        case .remove(let offset, _, _): gone.insert(offset)
        case .insert(let offset, _, _): added.insert(offset)
        }
    }
    var result: [Word] = []
    var old = 0, at = 0
    while old < words.count || at < new.count {
        if old < words.count, at < new.count, !gone.contains(old), !added.contains(at) {
            result.append(Word(text: new[at], start: words[old].start, end: words[old].end))
            old += 1
            at += 1
            continue
        }
        let firstOld = old, firstNew = at
        while old < words.count, gone.contains(old) { old += 1 }
        while at < new.count, added.contains(at) { at += 1 }
        let term = new[firstNew..<at].joined(separator: " ")
        if old > firstOld, !term.isEmpty {
            result.append(Word(text: term, start: words[firstOld].start, end: words[old - 1].end))
        } else if !term.isEmpty, !result.isEmpty {
            // Words with nothing taken out for them: said with the word before, as far as times go.
            result[result.count - 1].text += " " + term
        } else if !term.isEmpty, let next = words.first {
            result.append(Word(text: term, start: next.start, end: next.start))
        }
        // Neither side moved: can't happen while the two sets describe these two lists, and mustn't loop.
        if old == firstOld, at == firstNew { break }
    }
    return result
}

/// A piece of a word as a speech model wrote it (a SentencePiece token: "▁" or a space begins a
/// word), with when it wrote it, in seconds.
struct TimedPiece {
    var text: String
    var start: Double
    var end: Double
}

/**
 * Words from the pieces a model wrote, each from its first piece's start to its last piece's end, as
 * FluidAudio's buildWordTimings makes them, except that punctuation doesn't count towards a word's
 * time. Nemotron writes a full stop or a danda late, sometimes after the next person has begun, and
 * a word stretched to it has its middle in their turn, so it went to the wrong voice (4 Hindi words
 * of 315 in the check for #188, none once the marks were left out).
 *
 * A mark keeps its place in the text: on the word it follows, or, written as a word of its own, on
 * the word before it (the word after, when it comes first).
 */
func wordsWithMarksUntimed(_ pieces: [TimedPiece]) -> [Word] {
    var words: [Word] = []
    /// Marks written before any word, waiting for the first one, and when they were written.
    var opening = ""
    var openingTimes: (start: Double, end: Double)?
    var text = ""
    var times: (start: Double, end: Double)?
    /// When the word's pieces were written, marks included.
    var written: (start: Double, end: Double)?

    func finish() {
        let word = text.trimmed
        defer { (text, times, written) = ("", nil, nil) }
        guard !word.isEmpty else { return }
        if let times {
            words.append(Word(text: opening + word, start: times.start, end: times.end))
            opening = ""
        } else if words.isEmpty {
            opening += word
            if let written { openingTimes = (openingTimes?.start ?? written.start, written.end) }
        } else {
            words[words.count - 1].text += word
        }
    }

    for piece in pieces where piece.text != "<blank>" && piece.text != "<pad>" {
        let begins = piece.text.hasPrefix("▁") || piece.text.hasPrefix(" ")
        if begins { finish() }
        let body = begins ? String(piece.text.dropFirst()) : piece.text
        text += body
        guard !body.trimmed.isEmpty else { continue }
        written = (written?.start ?? piece.start, piece.end)
        if !body.unicodeScalars.allSatisfy({ CharacterSet.punctuationCharacters.contains($0) || CharacterSet.symbols.contains($0) || CharacterSet.whitespaces.contains($0) }) {
            times = (times?.start ?? piece.start, piece.end)
        }
    }
    finish()
    // Nothing but marks in the whole stretch: they're its one word, when they were written.
    if words.isEmpty, !opening.isEmpty, let openingTimes { words.append(Word(text: opening, start: openingTimes.start, end: openingTimes.end)) }
    return words
}

/// A stretch of speech still going this close to the end of the audio so far may not be over.
private let stillSpeaking = 0.6

/**
 * Of the stretches of speech found in audio that's still being recorded: how many are finished (a
 * pause follows them), and how many of the samples are dealt with. A stretch still going at the end
 * is left for next time, with a quarter of a second before it so its beginning is heard whole; in
 * silence, all but the last second is done with. On the `last` pass the recording is over, so
 * everything is finished: otherwise the call's final sentence would never be shown.
 */
func finishedSpeech(_ segments: [(start: Double, end: Double)], samples: Int, last: Bool) -> (finished: Int, consumed: Int) {
    if last { return (segments.count, samples) }
    let duration = Double(samples) / Double(sampleRate)
    var consumed = 0
    for (i, segment) in segments.enumerated() {
        if segment.end > duration - stillSpeaking {
            return (i, max(consumed, Int(segment.start * Double(sampleRate)) - sampleRate / 4))
        }
        consumed = min(samples, Int((segment.end * Double(sampleRate)).rounded(.up)))
    }
    return (segments.count, max(consumed, samples - sampleRate))
}
