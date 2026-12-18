// The live transcript: while a call is being recorded, a helper process (Oatcake --live <recording
// folder>) reads the audio as the recorder writes it and prints each stretch of speech once it's
// finished, as JSON lines. With Settings › General › Name voices during the call, each line from the
// call side gets a fingerprint, and the name of someone Oatcake knows by voice or you've named on
// another line. Who said what is still worked out properly after the call.

import FluidAudio
import Foundation

/// One line of the live transcript: what was heard on your microphone, or on the call audio.
public struct LiveTranscriptLine: Codable, Equatable, Identifiable, Sendable {
    public enum Track: String, Codable, Sendable { case mic, system }
    public let track: Track
    /// Seconds into the call, as the saved transcript has them: the time in the track, after `offset`.
    public let start: Double
    public var end: Double
    public var text: String
    /// Who said a line from the call side, when it's known: nil until then.
    public var speaker: String?
    /// Seconds into the recording at which the line's track starts (meta.json's micOffset or
    /// systemOffset): a microphone can start a moment after the call audio, or minutes after when
    /// there was none until one was plugged in. Less this, `start` and `end` are the time in the track.
    public let offset: Double
    /// "mic 12.4". Kept rather than worked out when asked: the live screen asks for every line's
    /// each time it's drawn. Not written out: it follows from the track and start.
    public let id: String

    private enum CodingKeys: String, CodingKey { case track, start, end, text, speaker, offset }

    public init(track: Track, start: Double, end: Double, text: String, speaker: String? = nil, offset: Double = 0) {
        self.track = track
        self.start = start
        self.end = end
        self.text = text
        self.speaker = speaker
        self.offset = offset
        id = "\(track.rawValue) \(start)"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(track: try c.decode(Track.self, forKey: .track), start: try c.decode(Double.self, forKey: .start),
                  end: try c.decode(Double.self, forKey: .end), text: try c.decode(String.self, forKey: .text),
                  speaker: try c.decodeIfPresent(String.self, forKey: .speaker), offset: try c.decodeIfPresent(Double.self, forKey: .offset) ?? 0)
    }
}

/// A new name for a line already shown (nil: nobody now).
public struct LiveSpeaker: Codable, Equatable, Sendable {
    public var line: String
    public var name: String?
}

/// What the live helper is doing before there are any lines to show.
public enum LiveStage: String, Codable, Sendable {
    case downloadingModels, loadingModels, listening

    public var title: String {
        switch self {
        case .downloadingModels: "Downloading the speech models (about 500 MB, first time only)"
        case .loadingModels: "Loading the speech models"
        case .listening: "Listening"
        }
    }
}

/// What the live helper prints: what it's doing, a line, new names for lines already shown, or why it stopped.
public struct LiveEvent: Codable, Equatable, Sendable {
    public var stage: LiveStage?
    public var line: LiveTranscriptLine?
    public var names: [LiveSpeaker]?
    public var error: String?
    public init(stage: LiveStage? = nil, line: LiveTranscriptLine? = nil, names: [LiveSpeaker]? = nil, error: String? = nil) {
        self.stage = stage
        self.line = line
        self.names = names
        self.error = error
    }
}

/// A line of the live transcript you've said who said. They're kept in the recording's
/// live-names.json, where the live transcript follows them during the call and Who's who after it.
public struct LiveName: Codable, Equatable, Sendable {
    /// The line's id (LiveTranscriptLine.id).
    public var line: String
    /// Seconds into the call audio (the track, not the recording), as Who's who's voices are.
    public var start: Double
    public var end: Double
    public var name: String

    public init(line: LiveTranscriptLine, name: String) {
        self.line = line.id
        start = line.start - line.offset
        end = line.end - line.offset
        self.name = name
    }
}

/**
 * The name you gave a line of the call side, if you did: the one given to that line or, when the
 * live transcript has started again and cut the call into lines afresh, the one given to the line
 * that covered most of this one (at least half of the shorter of the two).
 */
public func liveName(for line: LiveTranscriptLine, in given: [LiveName]) -> LiveName? {
    if let same = given.last(where: { $0.line == line.id }) { return same }
    let start = line.start - line.offset, end = line.end - line.offset
    func overlap(_ name: LiveName) -> Double { min(name.end, end) - max(name.start, start) }
    return given
        .filter { line.track == .system && overlap($0) > 0 && overlap($0) >= 0.5 * min($0.end - $0.start, end - start) }
        .max { overlap($0) < overlap($1) }
}

public enum LiveNames {
    static let file = "live-names.json"

    public static func load(_ dir: URL) -> [LiveName] {
        tryJSON([LiveName].self, dir.appendingPathComponent(file)) ?? []
    }

    public static func save(_ names: [LiveName], in dir: URL) throws {
        try writeAtomic(dir.appendingPathComponent(file), try encodeJSON(names))
    }
}

/// A line from the call side, by its fingerprint: how it scores against each person Oatcake knows by
/// voice is worked out once, as that never changes during the call.
struct LiveVoice {
    var line: String
    var embedding: [Float]
    var known: [String: Float]

    init(line: String, embedding: [Float], known: Voiceprints) {
        self.line = line
        self.embedding = normalise(embedding)
        self.known = known.scores(self.embedding)
    }
}

/**
 * Names the call side's lines, in the order they were said. A line you named is that person's. Any
 * other is whoever it sounds like, by the same rule as review's "Recognised from before" (0.6, and
 * 0.1 ahead of anyone else), against the fingerprints Oatcake has kept and against this call's own
 * lines, averaged for each person named so far. So someone you name once is followed for the rest of
 * the call, and so are earlier lines that sound like them. Naming a line someone else when it sounds
 * like a person Oatcake knows puts that person's kept fingerprints aside for the call: you've said
 * that voice isn't them.
 *
 * One line is a noisy fingerprint next to the average of a whole call, and a line can hold two
 * people, so the names are for following the call: Who's who after it works from whole voices. On a
 * 39-minute AMI meeting (ES2004c), with fingerprints kept from an earlier one, 91% of the speaking
 * time was named right and 1% wrong (a line shared by two people); with nobody known and one line of
 * 4 s or more named for each person, 91% right and none wrong (75% right when the lines named were
 * only 2 s).
 */
func nameLiveVoices(_ voices: [LiveVoice], named: [String: String]) -> [String: String] {
    LiveVoiceMatching(voices, named: named).names
}

/// nameLiveVoices part way through the call: the names so far, and each person's lines added up, to
/// go on with the next line from.
struct LiveVoiceMatching {
    private let named: [String: String]
    private var sums: [String: [Float]] = [:]
    private var overruled = Set<String>()
    private(set) var names: [String: String] = [:]

    init(_ voices: [LiveVoice], named: [String: String]) {
        self.named = named
        // What you've said goes from the start of the call: it's who they are.
        for voice in voices {
            guard let name = named[voice.line] else { continue }
            add(name, voice.embedding)
            overruled.formUnion(voice.known.filter { $0.key != name && $0.value >= matchThreshold }.keys)
        }
        for voice in voices { follow(voice) }
    }

    /// Names the next line, after those so far. One you named keeps that name; it counted from the
    /// start, so a line you've named that hasn't been counted needs the whole call named again.
    mutating func follow(_ voice: LiveVoice) {
        if let name = named[voice.line] {
            names[voice.line] = name
            return
        }
        var scores = voice.known.filter { !overruled.contains($0.key) }
        for (name, sum) in sums { scores[name] = max(scores[name] ?? -1, cosine(voice.embedding, normalise(sum))) }
        guard let match = bestMatch(scores) else { return }
        names[voice.line] = match.name
        add(match.name, voice.embedding)
    }

    private mutating func add(_ name: String, _ embedding: [Float]) {
        sums[name] = zip(sums[name] ?? [Float](repeating: 0, count: embedding.count), embedding).map(+)
    }
}

/**
 * The names on the call side's lines as the live helper goes (Name voices), kept from one look to the
 * next. A line that arrives is named after the lines before it, as nameLiveVoices would name it as
 * the last of the call; the lines before keep their names, as nothing they were named from has
 * changed. Only a change to what you've named can change those: a name given or taken back, or a
 * line arriving that a name you gave covers (the live transcript having started again). Then the
 * whole call is named again, as it used to be at every look.
 */
struct LiveVoiceNames {
    private var calls: [LiveTranscriptLine] = []
    private var voices: [LiveVoice] = []
    private var given: [LiveName] = []
    /// The call's lines you've named, by id, as `given` has them.
    private var named: [String: String] = [:]
    private var matching = LiveVoiceMatching([], named: [:])
    /// The name on each line of the call side as last said.
    private var shown: [String: String] = [:]

    /// A look's new lines (both sides), the fingerprints of those that have one, and the names you've
    /// given as they are now. Puts each new line's name on it, and says which lines already shown
    /// have a different name now.
    mutating func look(_ lines: inout [LiveTranscriptLine], voices new: [LiveVoice], given now: [LiveName]) -> [LiveSpeaker] {
        let arrived = lines.filter { $0.track == .system }
        calls += arrived
        voices += new
        guard !lines.isEmpty || now != given else { return [] }
        var changed: [LiveSpeaker] = []
        let yours = arrived.filter { liveName(for: $0, in: now) != nil || named[$0.id] != nil }
        if now == given && yours.isEmpty {
            for voice in new { matching.follow(voice) }
            for line in arrived { shown[line.id] = matching.names[line.id] }
        } else {
            given = now
            named = [:]
            for line in calls { if let name = liveName(for: line, in: given) { named[line.id] = name.name } }
            matching = LiveVoiceMatching(voices, named: named)
            let names = matching.names.merging(named) { _, yours in yours }
            let new = Set(lines.map(\.id))
            changed = calls.map(\.id).filter { !new.contains($0) && names[$0] != shown[$0] }.map { LiveSpeaker(line: $0, name: names[$0]) }
            shown = names
        }
        for i in lines.indices { lines[i].speaker = shown[lines[i].id] }
        return changed
    }
}

/**
 * The live transcript as the live screen shows it: the lines in the order they were said (those that
 * start together in the order they arrived), without microphone lines that only repeat the call audio
 * (the other side coming out of your speakers). Kept up to date as each line arrives or is named,
 * rather than worked out again from the whole call each time: a long call has thousands of lines, and
 * one more only changes what's around it. Your line is held up against the call lines near it when it
 * arrives, and again when a call line arrives near it, as the call side can come after your echo of it.
 */
public struct LiveTranscript: Sendable {
    /// What the live screen shows.
    public private(set) var shown: [LiveTranscriptLine] = []
    /// When each line in `shown` arrived (the first is 0), to find it again among lines that start with it.
    private var shownArrived: [Int] = []
    private var arrived = 0
    /// The call side's lines and yours, by when they start, and the longest of each: the lines that
    /// could be near a moment start no further than that before it.
    private var call: [Line] = []
    private var longestCall = 0.0
    private var mic: [(line: Line, arrived: Int)] = []
    private var longestMic = 0.0
    /// Your lines that repeat the call (by when they arrived). More call lines only add to what a line
    /// could be repeating, so once one is an echo it stays one.
    private var echoes = Set<Int>()
    /// The first line with each id, which is the one a name goes on.
    private var firstWith: [String: (arrived: Int, start: Double)] = [:]

    public init() {}

    public mutating func add(_ line: LiveTranscriptLine) {
        let arrival = arrived
        arrived += 1
        if firstWith[line.id] == nil { firstWith[line.id] = (arrival, line.start) }
        let said = Line(speaker: line.track == .system ? "A" : me, start: line.start, end: line.end, text: line.text)
        switch line.track {
        case .system:
            call.insert(said, at: firstStarting(after: said.start, in: call.lazy.map(\.start)))
            longestCall = max(longestCall, said.end - said.start)
            for i in near(said, in: mic.lazy.map(\.line.start), longest: longestMic) where !echoes.contains(mic[i].arrived) && repeatsCall(mic[i].line) {
                echoes.insert(mic[i].arrived)
                if let at = place(of: mic[i].arrived, start: mic[i].line.start) {
                    shown.remove(at: at)
                    shownArrived.remove(at: at)
                }
            }
        case .mic:
            mic.insert((said, arrival), at: firstStarting(after: said.start, in: mic.lazy.map(\.line.start)))
            longestMic = max(longestMic, said.end - said.start)
            if repeatsCall(said) {
                echoes.insert(arrival)
                return
            }
        }
        // After any that start with it: they arrived first.
        let at = firstStarting(after: line.start, in: shown.lazy.map(\.start))
        shown.insert(line, at: at)
        shownArrived.insert(arrival, at: at)
    }

    /// A new name for the first line with this id (nil: nobody now).
    public mutating func name(_ id: String, _ name: String?) {
        guard let line = firstWith[id], let at = place(of: line.arrived, start: line.start) else { return }
        shown[at].speaker = name
    }

    /// Whether a line of yours repeats the call lines around it.
    private func repeatsCall(_ mine: Line) -> Bool {
        isEcho(mine, Array(call[near(mine, in: call.lazy.map(\.start), longest: longestCall)]))
    }

    /// Where a line is in `shown`, if it's shown.
    private func place(of arrival: Int, start: Double) -> Int? {
        var at = firstStarting(after: start, in: shown.lazy.map(\.start), including: true)
        while at < shown.count && shown[at].start == start {
            if shownArrived[at] == arrival { return at }
            at += 1
        }
        return nil
    }
}

/// The lines (by when they start, none longer than `longest`) that could be within `echoWindow` of
/// `line`, as `isEcho` has it: any other starts too long before it, or after it.
private func near(_ line: Line, in starts: some RandomAccessCollection<Double>, longest: Double) -> Range<Int> {
    let from = firstStarting(after: line.start - echoWindow - max(0, longest), in: starts, including: true)
    return from..<max(from, firstStarting(after: line.end + echoWindow, in: starts))
}

/// Where the first of `starts` (in order) that's after `time` is, or at it with `including`.
private func firstStarting(after time: Double, in starts: some RandomAccessCollection<Double>, including: Bool = false) -> Int {
    var low = 0, high = starts.count
    while low < high {
        let mid = (low + high) / 2
        let start = starts[starts.index(starts.startIndex, offsetBy: mid)]
        if start < time || (!including && start == time) { low = mid + 1 } else { high = mid }
    }
    return low
}

/// Stand-ins for whoever is on the call side of the live transcript: nobody could mistake one for a
/// real name, and the real ones arrive after the call.
public let callPlaceholders = [
    "Mystery Guest", "Speaker McSpeakerface", "Name Pending", "Voice To Be Named", "Captain Placeholder", "The Other End",
    "Somebody Important", "Guest Star", "To Be Announced", "Whoever That Is", "Unnamed Legend", "A Voice On The Call",
]

/**
 * A stand-in for whoever said one line on the call side. Every line gets its own, picked at random
 * the first time the line is shown and kept for it from then on, and never the one the line before
 * got, so each turn reads as someone new until the real names arrive. Only the call being recorded
 * is remembered.
 */
public func callPlaceholder(for recording: String, lineAt start: Double) -> String {
    placeholderLock.withLock {
        if chosenFor != recording {
            chosenFor = recording
            chosenPlaceholders = [:]
            lastPlaceholder = nil
        }
        let line = Int((start * 10).rounded())
        if let chosen = chosenPlaceholders[line] { return chosen }
        let chosen = callPlaceholders.filter { $0 != lastPlaceholder }.randomElement()!
        chosenPlaceholders[line] = chosen
        lastPlaceholder = chosen
        return chosen
    }
}
// These three are only read and written inside `placeholderLock`.
private let placeholderLock = NSLock()
nonisolated(unsafe) private var chosenFor = ""
nonisolated(unsafe) private var chosenPlaceholders: [Int: String] = [:]
nonisolated(unsafe) private var lastPlaceholder: String?

/// The most of a track transcribed in one go: a helper started again partway through a call (Name
/// voices turned on, or Oatcake reopened) catches up two minutes at a time, showing each stretch's
/// lines as it goes, rather than showing nothing until it has been through the whole call.
let liveStretch = 2 * 60 * sampleRate

/**
 * The sample at which a track was next paused after `sample`, if it was. The live transcript reads
 * a track only as far as that in one go: what was said before a pause is finished there (nothing
 * more of it is coming), and it's never transcribed together with what was said after, which would
 * make one line of two moments.
 */
func nextPause(after sample: Int, in pauses: [Double]) -> Int? {
    pauses.map { Int(($0 * Double(sampleRate)).rounded()) }.filter { $0 > sample }.min()
}

/// What the recorder has said of each track, as the live transcript reads it.
struct TrackTimes: Equatable {
    /// Seconds into the recording at which the track starts: what the analysis adds to a track's
    /// times to place the saved transcript's lines. Nil until the track has its first sample.
    var micStart: Double?
    var systemStart: Double?
    /// Where the track was paused, in seconds into the track.
    var micPauses: [Double]
    var systemPauses: [Double]
}

/**
 * Where each track starts and was paused, from one read: meta.json once the recorder has finished,
 * and its status until then, which says where a track starts once it has its first sample. Nil when
 * neither file can be read.
 */
func trackTimes(in dir: URL) -> TrackTimes? {
    if let meta = tryJSON(RecorderMeta.self, dir.appendingPathComponent(RecorderFile.meta)) {
        return TrackTimes(micStart: meta.micOffset, systemStart: meta.systemOffset, micPauses: meta.micPauses ?? [], systemPauses: meta.systemPauses ?? [])
    }
    return tryJSON(RecorderStatus.self, dir.appendingPathComponent(RecorderFile.status)).map {
        TrackTimes(micStart: $0.micOffset, systemStart: $0.systemOffset, micPauses: $0.micPauses ?? [], systemPauses: $0.systemPauses ?? [])
    }
}

/**
 * Transcribes a recording while it's being made, reporting each line as it's finished. Returns once
 * the recorder has finished (meta.json is there) and everything it wrote has been transcribed, or
 * the recording has been thrown away. Oatcake itself going ends the helper from outside this
 * (whenParentChanges, in the helper's main.swift), at any point, the models' loading included.
 */
public func transcribeLive(_ dir: URL, report: @escaping (LiveEvent) -> Void) async throws {
    let config = Config.load()
    report(LiveEvent(stage: SpeechModels.needsDownload(config.asrModel, jargon: config.jargon) ? .downloadingModels : .loadingModels))
    let transcriber = try await SpeechModels.loadTranscriber(config.asrModel, language: config.asrLanguage, jargon: config.jargon)
    // The voice models (about 180 MB of memory) only when voices are named. If they won't load, the
    // transcript goes on without names.
    var fingerprints: OfflineDiarizerManager?
    if config.liveVoices { fingerprints = try? await SpeechModels.loadDiarizer(live: true) }
    // Only the call side is named, and you're on the microphone (as analyse has it).
    let known = Voiceprints.load(Paths.voiceprints).without(you: config.myName)
    var naming = LiveVoiceNames()
    report(LiveEvent(stage: .listening))
    // What's left of each track to deal with. The call audio first, so a line of yours that only
    // echoes it is recognised as an echo straight away.
    var done: [(track: LiveTranscriptLine.Track, file: String, tail: TrackTail)] = [(.system, "system.pcm", TrackTail()), (.mic, "mic.pcm", TrackTail())]
    // Where each track was paused, and where it starts in the recording, as last read: a status
    // caught missing doesn't lose them.
    var paused: (mic: [Double], system: [Double]) = ([], [])
    var starts: (mic: Double?, system: Double?) = (nil, nil)
    while true {
        guard FileManager.default.exists(dir) else { return }
        let finished = FileManager.default.exists(dir.appendingPathComponent("meta.json"))
        // What the recorder has said, read once a look and before any of the audio is, so that audio
        // from after a pause is never read without the pause being known: the recorder says where it
        // paused before it writes anything more.
        if let said = trackTimes(in: dir) {
            starts = (said.micStart ?? starts.mic, said.systemStart ?? starts.system)
            paused = (said.micPauses, said.systemPauses)
        }
        // Where each track is next paused, after what's dealt with.
        let nextPauses = done.map { nextPause(after: $0.tail.start, in: $0.track == .mic ? paused.mic : paused.system) }
        // Each track that has started is read before either is transcribed: read after the call audio
        // was, the microphone could have been paused and resumed meanwhile, unknown to this look.
        for i in done.indices where (done[i].track == .mic ? starts.mic : starts.system) != nil {
            let reach = min(liveStretch, nextPauses[i].map { $0 - done[i].tail.start } ?? liveStretch)
            done[i].tail.read(dir.appendingPathComponent(done[i].file), upTo: reach)
        }
        var lines: [LiveTranscriptLine] = []
        var voices: [LiveVoice] = []
        // A whole stretch read: there's more of the track after it, so it's gone on to straight away.
        var behind = false
        for i in done.indices {
            // A track's lines go after where it starts in the recording, as the saved transcript's do.
            // The recorder says so within a second of the track's first sample: until then it waits.
            guard let trackStart = done[i].track == .mic ? starts.mic : starts.system else { continue }
            let pause = nextPauses[i]
            let fresh = done[i].tail.samples
            // Everything up to a pause is in hand: it's finished, like the end of the recording.
            let atPause = pause.map { done[i].tail.start + fresh.count == $0 } ?? false
            if atPause, fresh.count < sampleRate / 2 {
                // Too little to hold a word: stepped over, so the next look starts after the pause.
                done[i].tail.drop(fresh.count)
                behind = true
                continue
            }
            guard fresh.count >= sampleRate / 2 else { continue }
            let more = fresh.count == liveStretch
            behind = behind || more || atPause
            // Once the recorder has finished, what's left is all there will be: its last words included.
            let (utterances, consumed) = try await transcriber.transcribeFinished(&done[i].tail, last: atPause || (finished && !more))
            let from = trackStart + Double(done[i].tail.start) / Double(sampleRate)
            let new = utterances.map {
                LiveTranscriptLine(track: done[i].track, start: $0.start + from, end: $0.end + from, text: $0.text, offset: trackStart)
            }
            if let fingerprints, done[i].track == .system, !utterances.isEmpty,
               let prints = try? await fingerprints.embedSpans(audioSource: ArrayAudioSampleSource(samples: fresh), spans: utterances.map { $0.start..<$0.end }),
               prints.count == new.count {
                voices += zip(new, prints).map { LiveVoice(line: $0.id, embedding: $1, known: known) }
            }
            lines += new
            done[i].tail.drop(consumed)
        }
        // Names follow your choices even without fingerprints (the voice models wouldn't load, or a
        // line couldn't be fingerprinted): a name you give or take back is shown on its line either way.
        if config.liveVoices {
            let changed = naming.look(&lines, voices: voices, given: LiveNames.load(dir))
            if !changed.isEmpty { report(LiveEvent(names: changed)) }
        }
        for line in lines { report(LiveEvent(line: line)) }
        if finished && !behind { return }
        if !behind { try await Task.sleep(for: .seconds(1.5)) }
    }
}

/**
 * When to say that the microphone has gone silent during a call. `since` is when it went quiet, for
 * the live screen, which says so for as long as it lasts. The notification is another matter: a
 * headset that cuts out room noise, or a quiet mic, is silent whenever you aren't talking, so one
 * for every quiet spell would go on all through a call you're listening to. It's given once a
 * recording, and once more after each change of microphone, which starts its half minute again.
 */
public struct MicSilence: Sendable {
    /// When the microphone in use went quiet, while it is.
    public private(set) var since: Date?
    private var device: String?
    private var said = false

    public init() {}

    /// The latest look: the microphone in use (nil for none) and whether nothing is arriving from
    /// it. True when the notification is due now.
    /// While the recording is `paused` nothing is heard from the microphone at all, which isn't the
    /// microphone being silent: the quiet spell is over, and one after Resume starts from there.
    public mutating func look(device: String?, quiet: Bool, paused: Bool = false, at now: Date) -> Bool {
        if device != self.device {
            self.device = device
            since = nil
            said = false
        }
        since = device != nil && quiet && !paused ? since ?? now : nil
        guard let since, now.timeIntervalSince(since) >= 30, !said else { return false }
        said = true
        return true
    }
}

/**
 * When to say that there's no call audio during a call. `since` is when it went quiet, for the live
 * screen. The notification comes once for each quiet spell, and only while a calling app has the
 * microphone: dictating notes on your own, there is no call audio to miss. A pause ends a quiet
 * spell, as sound does: nothing is heard while paused, so the half minute starts again at Resume.
 */
public struct CallSilence: Sendable {
    /// When the call audio went quiet, while it is.
    public private(set) var since: Date?
    private var said = false

    public init() {}

    /// The latest look. True when the notification is due now.
    public mutating func look(quiet: Bool, paused: Bool = false, callOnMic: Bool, at now: Date) -> Bool {
        guard quiet, !paused else {
            since = nil
            said = false
            return false
        }
        let since = self.since ?? now
        self.since = since
        guard now.timeIntervalSince(since) >= 30, !said, callOnMic else { return false }
        said = true
        return true
    }
}
