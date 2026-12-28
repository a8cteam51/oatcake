// Turns a recording into analysis.json: transcribed lines from both tracks, the call audio split
// into speakers A, B, C… (and the microphone too, when several people are on it), voice matches,
// and short clips per speaker for review. The app runs this in a helper process (Oatcake --analyse
// <dir>), so a crash or the speech models' memory never touches the window or a recording in
// progress. Names for the voices nobody recognised are then suggested from the conversation by the
// language model (suggestNames), which the app itself runs.

import Foundation

public let me = "me"

public struct Line: Codable, Equatable, Sendable {
    /// `me`, or a speaker letter for a voice told apart (the call audio's, or the microphone's when
    /// several people are on it).
    public var speaker: String
    /// Seconds from the start of the recording.
    public var start: Double
    public var end: Double
    public var text: String
}

public struct Quote: Codable, Equatable, Sendable {
    public var text: String
    public var start: Double
    public var end: Double
    /// A WAV file in the recording's clips folder.
    public var clip: String
}

public struct Suggestion: Codable, Equatable, Sendable {
    /// Recognised from before, guessed from the conversation, named by you in the live transcript, or
    /// the name the meeting's transcript had for whoever was talking then, when that transcript is
    /// being regenerated (namesFromBefore).
    public enum How: String, Codable, Sendable { case voice, transcript, live, earlier }
    public var name: String
    public var how: How
    public var detail: String
    /// How close a voice match is (0–1). nil for a name from the conversation, and in analyses made before this was kept.
    public var score: Double? = nil
    /// Who else you said this voice was during the call, when you gave it more than one person's name
    /// on two lines or more each (liveNameSuggestions): which of them it is, only you can say. `name`
    /// is the one it had for the most of its time. nil for every other suggestion.
    public var alsoNamed: [String]? = nil
    /// The name the voice's card in Who's who starts with: none when you gave it several, so saving
    /// without choosing one remembers it as nobody.
    public var startingName: String { alsoNamed == nil ? name : "" }
}

public struct SpeakerInfo: Codable, Equatable, Sendable {
    public var id: String
    public var seconds: Double
    public var embedding: [Float]?
    public var suggestion: Suggestion?
    public var quotes: [Quote]
    /// A voice on your microphone, told apart because several people were on it; nil for the call's.
    public var microphone: Bool? = nil
}

public struct Analysis: Codable, Sendable {
    public struct Me: Codable, Sendable {
        public var seconds: Double
        public var quotes: [Quote]
    }
    public var title: String
    public var startedAt: String
    public var endedAt: String
    public var lines: [Line]
    public var speakers: [SpeakerInfo]
    public var echoLinesRemoved: Int
    /// Your microphone: talking time and a few clips.
    public var me: Me?
    /// Steps that were skipped, shown on the review screen.
    public var warnings: [String]
    /// The model the embeddings came from. Missing from analyses made by the Electron version, whose
    /// fingerprints can't be saved as voiceprints any more.
    public var embeddingModel: String?
    /// Why the language model's name suggestions were skipped, when they were.
    public var nameSuggestionError: String? = nil
}

extension Analysis {
    /// How earlier versions noted skipped name suggestions: as one of the warnings.
    private static let skippedNames = "Name suggestions skipped: "

    // Read field by field so that an analysis.json written by an earlier version still opens: it
    // has no nameSuggestionError, and says the same thing as a warning, which is moved across.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decode(String.self, forKey: .title)
        startedAt = try c.decode(String.self, forKey: .startedAt)
        endedAt = try c.decode(String.self, forKey: .endedAt)
        lines = try c.decode([Line].self, forKey: .lines)
        speakers = try c.decode([SpeakerInfo].self, forKey: .speakers)
        echoLinesRemoved = try c.decode(Int.self, forKey: .echoLinesRemoved)
        me = try c.decodeIfPresent(Me.self, forKey: .me)
        warnings = try c.decode([String].self, forKey: .warnings)
        embeddingModel = try c.decodeIfPresent(String.self, forKey: .embeddingModel)
        nameSuggestionError = try c.decodeIfPresent(String.self, forKey: .nameSuggestionError)
        if nameSuggestionError == nil, let old = warnings.firstIndex(where: { $0.hasPrefix(Self.skippedNames) }) {
            nameSuggestionError = String(warnings.remove(at: old).dropFirst(Self.skippedNames.count))
        }
    }
}

/// Where an analysis has got to. The helper does everything up to matching voices; the app does
/// the last, once the helper has finished.
public enum AnalysisStage: String, Codable, CaseIterable, Sendable {
    case downloadingModels, loadingModels
    case transcribingMic, transcribingCall, tellingVoicesApart, matchingVoices, suggestingNames

    /// The five steps shown as "step N of 5".
    public static let steps: [AnalysisStage] = [.transcribingMic, .transcribingCall, .tellingVoicesApart, .matchingVoices, .suggestingNames]

    /// Whether this is one of the five counted steps, rather than getting the speech models ready.
    public var isStep: Bool { Self.steps.contains(self) }

    /// 1 to 5; downloads and model loading count as step 1.
    public var number: Int { (Self.steps.firstIndex(of: self) ?? 0) + 1 }

    /// What the screen says while it's going on.
    public var title: String {
        switch self {
        case .downloadingModels: "Downloading speech models (about 500 MB, first run only)"
        case .loadingModels: "Loading speech models"
        case .transcribingMic: "Transcribing your microphone"
        case .transcribingCall: "Transcribing the call audio"
        case .tellingVoicesApart: "Telling voices apart"
        case .matchingVoices: "Matching voices"
        case .suggestingNames: "Suggesting names from the conversation"
        }
    }
}

/// What kind of thing stopped an analysis, for saying it in plain words. The raw message goes with it.
public enum AnalysisFailure: String, Codable, Sendable {
    /// call.json or meta.json couldn't be read.
    case unreadableRecording
    /// A file the analysis needed wasn't there (one of the tracks).
    case missingAudio
    /// The speech models couldn't be downloaded or loaded.
    case speechModels
    /// A proxy on this Mac stopped the speech models downloading (isProxyFailure).
    case proxy
    /// The speech models were still loading long after a load that works is done (SpeechModels.loadLimit).
    case modelsStuck
    /// The helper process went without saying why (the app's own finding, not the helper's).
    case helperStopped
    case other
}

/// An analysis failure that knows what kind it is.
struct AnalysisError: LocalizedError {
    var failure: AnalysisFailure
    var underlying: Error
    var errorDescription: String? { underlying.localizedDescription }
}

/// What kind of failure an error from `analyse` is.
public func analysisFailure(_ error: Error) -> AnalysisFailure {
    if let known = error as? AnalysisError { return known.failure }
    let missing: [CocoaError.Code] = [.fileNoSuchFile, .fileReadNoSuchFile]
    if let cocoa = error as? CocoaError, missing.contains(cocoa.code) { return .missingAudio }
    return .other
}

/// Runs one part of the analysis, marking whatever it throws as that kind of failure: a proxy's, when
/// a proxy stopped the speech models downloading.
private func during<T>(_ failure: AnalysisFailure, _ work: () async throws -> T) async throws -> T {
    do {
        return try await work()
    } catch let known as AnalysisError {
        throw known
    } catch {
        throw AnalysisError(failure: failure == .speechModels && isProxyFailure(error) ? .proxy : failure, underlying: error)
    }
}

/**
 * What `work` gives, unless it's still at it `limit` seconds after `progress` last changed (or it
 * began): then it's given up on (modelsStuck). For loading the speech models, which can stick inside
 * Core ML, where cancelling doesn't reach and the thread it's on never comes back. So the limit is
 * kept on a queue of its own, and `work` isn't waited for once it's up: only for a helper process,
 * which ends then and takes it along. `progress` is looked at `every` so many seconds. Time the Mac
 * spends asleep doesn't count.
 */
func givingUp<T>(after limit: TimeInterval, every: TimeInterval, unlessChanging progress: @escaping @Sendable () -> Int64,
                 _ work: @escaping @Sendable () async throws -> sending T) async throws -> sending T {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
        // Whichever is first, the work or the limit, takes it, and the other finds it gone.
        let waiting = Locked<CheckedContinuation<T, Error>?>(continuation)
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "oatcake.load-time-limit"))
        let last = Locked((progress: progress(), at: DispatchTime.now()))
        timer.setEventHandler {
            let now = progress()
            guard now == last.value.progress else { return last.value = (now, .now()) }
            guard DispatchTime.now() >= last.value.at + limit else { return }
            timer.cancel()
            waiting.take()?.resume(throwing: AnalysisError(failure: .modelsStuck, underlying: OatcakeError(
                "The speech models still weren’t loaded after \(longDuration(limit)) with nothing more of them arriving, so the analysis was stopped.")))
        }
        timer.schedule(deadline: .now() + every, repeating: every)
        timer.resume()
        Task {
            do {
                let result = try await work()
                waiting.take()?.resume(returning: result)
            } catch {
                waiting.take()?.resume(throwing: error)
            }
            timer.cancel()
        }
    }
}

/**
 * Whether a proxy stopped this: CFNetwork's 306 (an HTTP proxy couldn't be reached), 307 (it wanted
 * other credentials), 310 (an HTTPS proxy couldn't be reached) or 311 (it answered CONNECT with
 * something else), anywhere in the error. FluidAudio passes them on bare, or inside its own errors
 * (DownloadError.downloadFailed's `underlying`), and Foundation inside NSUnderlyingErrorKey; both are
 * looked through. The domain is spelled out: it's kCFErrorDomainCFNetwork's value.
 */
public func isProxyFailure(_ error: Error) -> Bool {
    proxyFailure(in: error, depth: 0)
}

private let proxyFailureCodes: Set<Int> = [306, 307, 310, 311]

private func proxyFailure(in error: Error, depth: Int) -> Bool {
    guard depth < 8 else { return false }
    let ns = error as NSError
    if ns.domain == "kCFErrorDomainCFNetwork", proxyFailureCodes.contains(ns.code) { return true }
    if let under = ns.userInfo[NSUnderlyingErrorKey] as? Error, proxyFailure(in: under, depth: depth + 1) { return true }
    return proxyFailure(inside: error, depth: depth + 1)
}

/// The errors held in a value's stored parts (an enum case's associated values, a struct's fields).
private func proxyFailure(inside value: Any, depth: Int) -> Bool {
    guard depth < 8 else { return false }
    for child in Mirror(reflecting: value).children {
        if let error = child.value as? Error {
            if proxyFailure(in: error, depth: depth + 1) { return true }
        } else if proxyFailure(inside: child.value, depth: depth + 1) {
            return true
        }
    }
    return false
}

/// One progress message from the analysis helper (a JSON line on its standard output).
public struct AnalysisProgress: Codable, Equatable, Sendable {
    public var stage: AnalysisStage?
    public var fraction: Double?
    public var done: Bool?
    public var error: String?
    /// What kind of failure `error` is.
    public var failure: AnalysisFailure?
    public init(stage: AnalysisStage? = nil, fraction: Double? = nil, done: Bool? = nil, error: String? = nil, failure: AnalysisFailure? = nil) {
        self.stage = stage
        self.fraction = fraction
        self.done = done
        self.error = error
        self.failure = failure
    }
}

public func analyse(_ dir: URL, config: Config = Config.load(), voiceprints file: URL = Paths.voiceprints,
                    report: @escaping (AnalysisProgress) -> Void) async throws {
    let (call, meta) = try await during(.unreadableRecording) {
        (try readJSON(CallInfo.self, dir.appendingPathComponent("call.json")), try readJSON(RecorderMeta.self, dir.appendingPathComponent("meta.json")))
    }
    // With the speech-to-text model chosen for this recording alone, when one was (Regenerate Transcript…).
    let config = config.transcribing(asrModel: call.asrModel, asrLanguage: call.asrLanguage)
    // A track that can't be read stops the analysis (missingAudio, when it isn't there): taken for
    // silence, the call would come out with no lines and could be saved that way, its audio deleted.
    // Mapped, not read: transcribing and telling voices apart read the mapped track a window at a time,
    // and clips are cut from it at the end, so neither track's floats (230 MB an hour) are ever made whole.
    let micTrack = try PcmFile(dir.appendingPathComponent(RecorderFile.micTrack))
    let systemTrack = try PcmFile(dir.appendingPathComponent(RecorderFile.systemTrack))

    report(.init(stage: SpeechModels.needsDownload(config.asrModel, jargon: config.jargon) ? .downloadingModels : .loadingModels))
    let (transcriber, diarizer) = try await during(.speechModels) {
        try await givingUp(after: SpeechModels.loadLimit, every: 30, unlessChanging: SpeechModels.bytesOnDisk) {
            (try await SpeechModels.loadTranscriber(config.asrModel, language: config.asrLanguage, jargon: config.jargon), try await SpeechModels.loadDiarizer())
        }
    }

    // With several people on the microphone, its voices are told apart too, as part of its step.
    let several = call.severalOnMic == true
    report(.init(stage: .transcribingMic, fraction: 0))
    let micUtterances = try await transcriber.transcribe(micTrack) { report(.init(stage: .transcribingMic, fraction: several ? $0 * 0.8 : $0)) }
    var (micTurns, micPrints): ([Turn], [String: [Float]]) = ([], [:])
    if several, !micUtterances.isEmpty {
        report(.init(stage: .transcribingMic, fraction: 0.8))
        (micTurns, micPrints) = try await diarize(micTrack, diarizer: diarizer)
    }

    report(.init(stage: .transcribingCall, fraction: 0))
    let systemUtterances = try await transcriber.transcribe(systemTrack) { report(.init(stage: .transcribingCall, fraction: $0)) }

    report(.init(stage: .tellingVoicesApart))
    let (turns, prints) = systemUtterances.isEmpty ? ([], [:]) : try await diarize(systemTrack, diarizer: diarizer)
    let letters = speakerLetters(turns)
    let systemLines = systemUtterances
        .flatMap { splitBySpeaker($0, turns: turns, letters: letters) }
        .map { Line(speaker: $0.speaker, start: $0.start + meta.systemOffset, end: $0.end + meta.systemOffset, text: $0.text) }

    // The microphone's voices take the letters after the call's. With nobody to tell apart (it's only
    // you, or nothing on it was speech to the voice model), its lines are yours.
    let micLetters = speakerLetters(micTurns, from: letters.isEmpty && !systemLines.isEmpty ? 1 : letters.count)
    let micLines = micUtterances
        .flatMap { micTurns.isEmpty ? [Line(speaker: me, start: $0.start, end: $0.end, text: $0.text)] : splitBySpeaker($0, turns: micTurns, letters: micLetters) }
        .map { Line(speaker: $0.speaker, start: $0.start + meta.micOffset, end: $0.end + meta.micOffset, text: $0.text) }
    let micByLetter = Dictionary(micLetters.map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
    var talking: [String: Double] = [:]
    for (turn, letter) in turns.map({ ($0, letters[$0.speaker]) }) + micTurns.map({ ($0, micLetters[$0.speaker]) }) {
        if let letter { talking[letter, default: 0] += turn.end - turn.start }
    }
    let echoes = echoVoices(micByLetter.compactMapValues { micPrints[$0] },
                            call: Dictionary(letters.compactMap { key, letter in prints[key].map { (letter, $0) } }, uniquingKeysWith: { a, _ in a }),
                            seconds: talking)

    // On speakers, the mic also hears the other side. Drop mic lines that repeat call audio, and with
    // several people on the mic, a voice of its own that is one of the call's.
    let keptMic = micLines.filter { !echoes.contains($0.speaker) && !isEcho($0, systemLines) }
    let lines = (keptMic + systemLines).sorted { $0.start < $1.start }

    report(.init(stage: .matchingVoices))
    let clips = dir.appendingPathComponent("clips", isDirectory: true)
    try FileManager.default.createDirectory(at: clips, withIntermediateDirectories: true)
    let voiceprints = Voiceprints.load(file)
    // You're among the voices only in a file's sound or on a microphone several people share.
    let callVoiceprints = call.imported == true ? voiceprints : voiceprints.without(you: config.myName)
    let byLetter = Dictionary(letters.map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
    let given = liveNameSuggestions(LiveNames.load(dir), turns: turns, letters: letters)
    // From the lines rather than the turns: when diarisation finds nothing, the call audio is all
    // speaker "A", and it still needs a card in review (or its lines would be dropped on save).
    var seen = Set<String>()
    let speakers: [SpeakerInfo] = try systemLines.map(\.speaker).filter { seen.insert($0).inserted }.map { id in
        let own = turns.filter { letters[$0.speaker] == id }
        let embedding = byLetter[id].flatMap { prints[$0] }
        let voice = embedding.flatMap { callVoiceprints.match($0) }
        let quotes = try clipsFor(systemLines.filter { $0.speaker == id }, prefix: id, offset: meta.systemOffset, into: clips) { ArraySlice(systemTrack.samples($0, $1)) }
        let seconds = own.isEmpty
            ? systemLines.filter { $0.speaker == id }.reduce(0) { $0 + $1.end - $1.start }
            : own.reduce(0) { $0 + $1.end - $1.start }
        // What you said during the call comes before what the voice sounds like.
        return SpeakerInfo(id: id, seconds: seconds, embedding: embedding,
                           suggestion: given[id] ?? voice.map { Suggestion(name: $0.name, how: .voice, detail: String(format: "voice match %.2f", $0.score), score: Double($0.score)) },
                           quotes: quotes)
    }

    // The microphone's voices, when several people were on it, named from fingerprints as the call's are.
    var seenOnMic = Set<String>()
    let micSpeakers: [SpeakerInfo] = try keptMic.map(\.speaker).filter { $0 != me && seenOnMic.insert($0).inserted }.map { id in
        let embedding = micByLetter[id].flatMap { micPrints[$0] }
        let voice = embedding.flatMap { voiceprints.match($0) }
        let quotes = try clipsFor(keptMic.filter { $0.speaker == id }, prefix: id, offset: meta.micOffset, into: clips) { ArraySlice(micTrack.samples($0, $1)) }
        return SpeakerInfo(id: id, seconds: micTurns.filter { micLetters[$0.speaker] == id }.reduce(0) { $0 + $1.end - $1.start }, embedding: embedding,
                           suggestion: voice.map { Suggestion(name: $0.name, how: .voice, detail: String(format: "voice match %.2f", $0.score), score: Double($0.score)) },
                           quotes: quotes, microphone: true)
    }

    // A few clips of your own voice, for review.
    let mine = keptMic.filter { $0.speaker == me }
    let meInfo = Analysis.Me(seconds: mine.reduce(0) { $0 + $1.end - $1.start },
                             quotes: try clipsFor(mine, prefix: "me", offset: meta.micOffset, into: clips) { ArraySlice(micTrack.samples($0, $1)) })

    let analysis = Analysis(title: call.title, startedAt: meta.startedAt, endedAt: meta.endedAt, lines: lines,
                            speakers: (speakers + micSpeakers).sorted { $0.seconds > $1.seconds },
                            echoLinesRemoved: micLines.count - keptMic.count, me: meInfo,
                            warnings: warnings(meta, jargonMissed: transcriber.jargonMissed),
                            embeddingModel: voiceprintModel)
    // Before analysis.json, so a quit can't leave the app's part (Recordings.lastStepFile) unmarked.
    FileManager.default.createFile(atPath: dir.appendingPathComponent(Recordings.lastStepFile).path, contents: nil)
    try writeAtomic(dir.appendingPathComponent("analysis.json"), try encodeJSON(analysis))
}

/// Less than this missing from a track isn't said: a cycle or two the Mac skipped is hundredths of
/// a second, which costs no words.
let lostAudioWorthSaying = 1.0

/**
 * What Who's who says when the recorder had to fill part of a track with silence: cycles the Mac
 * skipped and audio there was no room for (RecorderMeta's Skipped and Dropped keys), a track at a
 * time. The tracks are whole and in step without it; what was said then isn't in them.
 */
func lostAudioWarning(_ meta: RecorderMeta) -> String? {
    let mic = (meta.micSkipped ?? 0) + (meta.micDropped ?? 0), system = (meta.systemSkipped ?? 0) + (meta.systemDropped ?? 0)
    let missing = [mic >= lostAudioWorthSaying ? "\(longDuration(mic)) of your microphone" : nil,
                   system >= lostAudioWorthSaying ? "\(longDuration(system)) of the call’s audio" : nil].compactMap { $0 }
    guard !missing.isEmpty else { return nil }
    return "The recording is missing about \(missing.joined(separator: " and ")): the Mac couldn’t keep up for a moment. What was said then isn’t in the transcript."
}

/// What Who's who says about the recording itself, and about a step its transcript went without.
func warnings(_ meta: RecorderMeta, jargonMissed: Bool = false) -> [String] {
    (meta.interrupted == true
        ? ["Recording stopped unexpectedly, so your lines may be slightly out of step with the call’s."]
        : [])
        + (lostAudioWarning(meta).map { [$0] } ?? [])
        + (jargonMissed
            ? ["This transcript was made without your jargon: the model that listens for it couldn’t be downloaded or opened. Oatcake tries again at your next call."]
            : [])
}

/**
 * The voices you named in the live transcript. A line counts towards the voice that said most of it
 * (when one did: a line two people shared says nothing about either), and a voice takes the name it
 * was given for the most of its time. Times are in the call audio, as the turns are.
 *
 * A voice given more than one person's name on two lines or more each (whichever spelling: voiceKey)
 * may be either, or both run together, so the others are said too (alsoNamed), and nobody's name is
 * put to it unasked. One line is a slip, and doesn't stop a call saving by itself. What's counted is
 * the lines you named, each once: not the lines Oatcake put the same name on because they sounded like
 * one of them, which one slip would bring along too, nor how many lines the live transcript has cut a
 * line you named into since.
 */
func liveNameSuggestions(_ given: [LiveName], turns: [Turn], letters: [String: String]) -> [String: Suggestion] {
    var votes: [String: [String: Double]] = [:]
    var lines: [String: [String: Int]] = [:]
    for line in given {
        var heard: [String: Double] = [:]
        // No turns: the call audio is all one voice, "A".
        if turns.isEmpty { heard["A"] = line.end - line.start }
        for turn in turns {
            let overlap = min(line.end, turn.end) - max(line.start, turn.start)
            if overlap > 0, let letter = letters[turn.speaker] { heard[letter, default: 0] += overlap }
        }
        guard let voice = heard.max(by: { $0.value < $1.value }), voice.value > 0,
              voice.value >= 0.6 * heard.values.reduce(0, +) else { continue }
        votes[voice.key, default: [:]][line.name, default: 0] += voice.value
        lines[voice.key, default: [:]][voiceKey(line.name), default: 0] += 1
    }
    var suggestions: [String: Suggestion] = [:]
    for (voice, names) in votes {
        let byTime = names.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)
        suggestions[voice] = Suggestion(name: byTime[0], how: .live, detail: "")
        let people = Set((lines[voice] ?? [:]).filter { $0.value >= 2 }.keys)
        guard people.count > 1 else { continue }
        var said: Set = [voiceKey(byTime[0])]
        suggestions[voice]?.alsoNamed = byTime.filter { people.contains(voiceKey($0)) && said.insert(voiceKey($0)).inserted }
    }
    return suggestions
}

/// The three longest lines of at least 1.5 s, in time order, each with a clip of up to 10 s.
/// `audio` gives the track's samples between two times in seconds.
private func clipsFor(_ lines: [Line], prefix: String, offset: Double, into dir: URL,
                      audio: (Double, Double) -> ArraySlice<Float>) throws -> [Quote] {
    let chosen = lines.filter { $0.end - $0.start >= 1.5 }.sorted { $0.text.count > $1.text.count }.prefix(3).sorted { $0.start < $1.start }
    return try chosen.enumerated().map { i, line in
        let clip = dir.appendingPathComponent("\(prefix)-\(i + 1).wav")
        let from = line.start - offset
        try writeWav(clip, audio(from, min(from + 10, line.end - offset)))
        return Quote(text: line.text, start: line.start, end: line.end, clip: clip.path)
    }
}

/// A, B … Z, then AA, AB …: a call with more than 26 voices doesn't give two of them the same letter.
func speakerLetter(_ index: Int) -> String {
    let letter = String(UnicodeScalar(UInt8(65 + index % 26)))
    return index < 26 ? letter : speakerLetter(index / 26 - 1) + letter
}

/// Letters by order of first appearance: A speaks first. The microphone's voices start `from` where
/// the call's left off, so no two voices share a letter.
func speakerLetters(_ turns: [Turn], from first: Int = 0) -> [String: String] {
    var letters: [String: String] = [:]
    for turn in turns.sorted(by: { $0.start < $1.start }) where letters[turn.speaker] == nil {
        letters[turn.speaker] = speakerLetter(first + letters.count)
    }
    return letters
}

/// Gives each word the speaker whose turn covers (or is nearest) its midpoint, then groups runs.
func splitBySpeaker(_ u: Utterance, turns: [Turn], letters: [String: String]) -> [Line] {
    guard !turns.isEmpty else { return [Line(speaker: "A", start: u.start, end: u.end, text: u.text)] }
    func speakerAt(_ w: Word) -> String {
        let mid = (w.start + w.end) / 2
        var best = turns[0]
        var bestGap = Double.infinity
        for t in turns {
            let gap = mid < t.start ? t.start - mid : mid > t.end ? mid - t.end : 0
            if gap < bestGap { (best, bestGap) = (t, gap) }
        }
        return letters[best.speaker] ?? "A"
    }
    // Without each word's time (SenseVoice), the whole stretch goes to whoever spoke most of it.
    if u.words.isEmpty {
        var spoke: [String: Double] = [:]
        for t in turns { spoke[t.speaker, default: 0] += max(0, min(t.end, u.end) - max(t.start, u.start)) }
        if let most = spoke.filter({ $0.value > 0 }).max(by: { ($0.value, $1.key) < ($1.value, $0.key) }) {
            return [Line(speaker: letters[most.key] ?? "A", start: u.start, end: u.end, text: u.text)]
        }
    }
    let words = u.words.isEmpty ? [Word(text: u.text, start: u.start, end: u.end)] : u.words
    var lines: [Line] = []
    for w in words {
        let speaker = speakerAt(w)
        if let last = lines.last, last.speaker == speaker {
            lines[lines.count - 1].text += " " + w.text
            lines[lines.count - 1].end = w.end
        } else {
            lines.append(Line(speaker: speaker, start: w.start, end: w.end, text: w.text))
        }
    }
    // Parakeet's own punctuation survives on the word text; tidy the spacing.
    return lines.map {
        var l = $0
        l.text = l.text.replacingOccurrences(of: #"\s+([,.!?;:])"#, with: "$1", options: .regularExpression).trimmed
        return l
    }
}

let echoWindow = 6.0

/// The words in a line, for comparing lines. Chinese and Japanese aren't written with spaces between
/// words, so each of their characters counts as one: otherwise a whole clause would be a "word", and
/// an echo heard slightly differently on the mic would never match.
func words(_ text: String) -> [String] {
    var found: [String] = []
    var word = ""
    for ch in text.lowercased() {
        if ch.unicodeScalars.allSatisfy(isHanOrKana) {
            if !word.isEmpty { found.append(word) }
            word = ""
            found.append(String(ch))
        } else if ch.isLetter || ch.isNumber || ch == "'" {
            word.append(ch)
        } else if !word.isEmpty {
            found.append(word)
            word = ""
        }
    }
    if !word.isEmpty { found.append(word) }
    return found
}

private func isHanOrKana(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.value {
    // Hiragana and katakana (not their punctuation, ゠ and ・), half-width katakana, and Han.
    case 0x3040...0x309F, 0x30A1...0x30FA, 0x30FC...0x30FF, 0xFF66...0xFF9D, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x2FFFF: true
    default: false
    }
}

private func pairs(_ w: [String]) -> [String] {
    w.count < 2 ? [] : (1..<w.count).map { "\(w[$0 - 1]) \(w[$0])" }
}

/**
 * A mic line is echo when most of its word pairs were said, in that order, on the call audio within
 * a few seconds. Pairs rather than single words, so a short reply made of the same common words
 * ("yes, I agree that's fine" after "I think that's fine, do you agree?") isn't mistaken for echo.
 */
public func isEcho(_ mic: Line, _ systemLines: [Line]) -> Bool {
    let own = pairs(words(mic.text))
    guard !own.isEmpty else { return false }
    let nearby = Set(systemLines
        .filter { $0.end >= mic.start - echoWindow && $0.start <= mic.end + echoWindow }
        .flatMap { pairs(words($0.text)) })
    return Double(own.filter(nearby.contains).count) / Double(own.count) >= 0.5
}

/**
 * The microphone's voices (by letter) that are one of the call's voices coming out of the speakers,
 * when several people are on the microphone. The line-by-line check above leaves the short lines
 * (it compares pairs of words), and a voice made of them sounds like the call voice it echoes.
 * Measured on an AMI meeting with two people on the call and two in the room: the echo voices
 * scored 0.78–0.90 against the call voices they echoed, the people in the room 0.29 at most. So
 * the bar is the one a voice match needs (0.6), well clear of both: the same person from another
 * microphone scored 0.74–0.84, and different people never more than 0.47.
 *
 * Sounding like a call voice isn't enough on its own. Someone in the room can be heard on the call
 * side too (coming back from the other end, or picked up faintly by another microphone): in the same
 * test, one of them had 24 s as a call voice, which their 81 s on the microphone scored 0.84 against.
 * An echo is only ever what was said on the call heard again, so a voice is taken for one only when
 * it has no more talking (`seconds`, by letter) than the call voices it sounds like put together.
 * Kept, an echo is a card that can be left out; dropped, a person's words would be lost.
 */
func echoVoices(_ mic: [String: [Float]], call: [String: [Float]], seconds: [String: Double]) -> Set<String> {
    Set(mic.filter { id, voice in
        let echoed = call.filter { cosine(voice, $0.value) >= matchThreshold }.keys
        return !echoed.isEmpty && seconds[id, default: 0] <= echoed.reduce(0) { $0 + seconds[$1, default: 0] }
    }.keys)
}

// MARK: - Names from the conversation

/// Whether a processed recording has a voice nobody has put a name to yet.
public func hasUnnamedVoices(_ dir: URL) -> Bool {
    (try? readJSON(Analysis.self, dir.appendingPathComponent("analysis.json")))?.speakers.contains { $0.suggestion == nil } ?? false
}

/**
 * Step 5: asks the language model who the unrecognised voices are, from what was said, and adds its
 * suggestions to analysis.json. A failure is noted there for the review screen rather than thrown:
 * the names can always be typed.
 */
public func suggestNames(_ dir: URL, config: Config) async {
    let file = dir.appendingPathComponent("analysis.json")
    guard var analysis = try? readJSON(Analysis.self, file), analysis.speakers.contains(where: { $0.suggestion == nil }) else { return }
    do {
        let names = try await namesFromTranscript(config, title: analysis.title, lines: analysis.lines, speakers: analysis.speakers)
        for i in analysis.speakers.indices where analysis.speakers[i].suggestion == nil {
            analysis.speakers[i].suggestion = names[analysis.speakers[i].id]
        }
    } catch is CancellationError {
        return
    } catch let error as URLError where error.code == .cancelled {
        return
    } catch {
        logFailure(.calls, "Suggesting names for a call's voices", error)
        analysis.nameSuggestionError = error.localizedDescription
    }
    // The recording may have been discarded meanwhile.
    guard FileManager.default.exists(file) else { return }
    orLog(.calls, "Saving the names suggested for a call's voices") { try writeAtomic(file, try encodeJSON(analysis)) }
}

private let namesSystem = "You work out who is speaking in a meeting transcript."

/// The shape the names come back in. The model's server holds the reply to it.
let namesSchema = #"{"type":"object","properties":{"speakers":{"type":"array","items":{"type":"object","properties":{"speaker":{"type":"string"},"name":{"type":["string","null"]},"quote":{"type":["string","null"]}},"required":["speaker","name","quote"]}}},"required":["speakers"]}"#

private func namesFromTranscript(_ config: Config, title: String, lines: [Line], speakers: [SpeakerInfo]) async throws -> [String: Suggestion] {
    let unknown = speakers.filter { $0.suggestion == nil }.map(\.id)
    func label(_ id: String) -> String {
        id == me ? "\(config.myName) (recorder)" : speakers.first { $0.id == id }?.suggestion.flatMap { $0.startingName.isEmpty ? nil : $0.startingName } ?? "Speaker \(id)"
    }
    let head = ["Meeting title: \(title)", config.jargonLine].filter { !$0.isEmpty }.joined(separator: "\n")
    let task = """
        Some speakers are only labelled "Speaker A", "Speaker B" and so on. For each of them, find their real name if the transcript gives it away: when someone says a name while asking a question and the very next line is that speaker answering, the name is theirs; or they introduce themselves ("Jane here"). Take a name only from words in the transcript. If nothing in the transcript shows the name, the name is null; never guess and never invent one.
        Unidentified speakers: \(unknown.map { "Speaker \($0)" }.joined(separator: ", "))
        Reply as JSON: {"speakers": [{"speaker": "A", "name": the name or null, "quote": the few words from the transcript that show it, or null}]}.
        """
    // People say who they are early on: a call too long for the model keeps its start.
    let reply = replyRoom(config.llm)
    let room = largestContext(config.llm) - windowTokens(for: namesSystem, head + task, reply: reply)
    var said: [String] = []
    var spoken: [String] = []
    var used = 0
    for line in lines {
        let text = "\(label(line.speaker)): \(line.text)"
        used += LocalModels.tokens(in: text) + 1
        if used > room, !said.isEmpty { break }
        said.append(text)
        spoken.append(line.text)
    }
    let transcript = said.joined(separator: "\n")
    let prompt = "\(head)\n\nTranscript:\n\(transcript)\n\n\(task)"
    let answer = try await withModel(config.llm, tokens: windowTokens(for: namesSystem, prompt, reply: reply)) { model, _ in
        try await model.complete([ChatMessage("system", namesSystem), ChatMessage("user", prompt)], schema: namesSchema, think: config.llm.reasoning.names, maxTokens: reply)
    }
    // Checked against the words alone: a name that's only there as someone else's label wasn't said.
    return namesIn(answer, unknown: unknown, transcript: spoken.joined(separator: "\n"), myName: config.myName)
}

/**
 * The names in the model's reply that can be believed: for a voice that was asked about, made of
 * words that are in the transcript, and not a label, a placeholder or your own name. A small model
 * asked for a name will sometimes make one up; one that was never said is thrown away here.
 */
func namesIn(_ reply: String, unknown: [String], transcript: String, myName: String) -> [String: Suggestion] {
    struct Reply: Decodable {
        struct Guess: Decodable {
            var speaker: String?
            var name: String?
            var quote: String?
        }
        var speakers: [Guess]
    }
    guard let parsed = try? parseJsonObject(Reply.self, reply) else { return [:] }
    // Whole words: "Smith" isn't said by a transcript that has "blacksmith" in it.
    func words(_ text: String) -> [Substring] { foldedForSearch(text).split { !$0.isLetter && !$0.isNumber } }
    let heard = Set(words(transcript))
    let mine = Set(foldedForSearch(myName).split(separator: " "))
    var names: [String: Suggestion] = [:]
    for guess in parsed.speakers {
        let id = (guess.speaker ?? "").replacingOccurrences(of: #"(?i)^speaker\s+"#, with: "", options: .regularExpression).trimmed.uppercased()
        guard unknown.contains(id), names[id] == nil, let name = guess.name?.trimmed, !name.isEmpty else { continue }
        let folded = foldedForSearch(name)
        guard !wordsForNothing.contains(folded), !["full name", "the name"].contains(folded), !folded.hasPrefix("speaker"),
              !Set(folded.split(separator: " ")).isSubset(of: mine),
              !words(name).isEmpty, words(name).allSatisfy(heard.contains)
                  // Chinese and Japanese have no spaces to find a whole word by: the name as written will do.
                  || name.unicodeScalars.contains(where: isHanOrKana) && foldedForSearch(transcript).contains(folded) else { continue }
        let quote = guess.quote?.trimmed ?? ""
        names[id] = Suggestion(name: name, how: .transcript, detail: wordsForNothing.contains(quote.lowercased()) ? "" : quote)
    }
    return names
}
