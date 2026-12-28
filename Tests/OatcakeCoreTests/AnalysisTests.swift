import AVFoundation
import Foundation
@testable import OatcakeCore
import Testing

@Suite struct AnalysisTests {
    @Test func echo() {
        let system = [Line(speaker: "A", start: 10, end: 14, text: "I think that's fine, do you agree?")]
        #expect(isEcho(Line(speaker: me, start: 11, end: 13, text: "I think that's fine"), system))
        #expect(!isEcho(Line(speaker: me, start: 15, end: 16, text: "Yes, I agree that's fine"), system))
        #expect(!isEcho(Line(speaker: me, start: 40, end: 42, text: "I think that's fine"), system))

        // Chinese has no spaces between words: its characters are compared, so an echo the mic heard
        // a little differently is still one, and a reply isn't.
        #expect(words("大家早上好，Oatcake 3.0") == ["大", "家", "早", "上", "好", "oatcake", "3", "0"])
        #expect(words("リリース・計画") == ["リ", "リ", "ー", "ス", "計", "画"] && words("ﾘﾘｰｽ") == ["ﾘ", "ﾘ", "ｰ", "ｽ"])
        let call = [Line(speaker: "A", start: 10, end: 14, text: "大家早上好，我们先快速过一下进度。")]
        #expect(isEcho(Line(speaker: me, start: 11, end: 13, text: "大家早上好我们先快速过一下进展"), call))
        #expect(!isEcho(Line(speaker: me, start: 15, end: 16, text: "好的，我同意。"), call))
    }

    @Test func splitsBySpeaker() {
        let words = [Word(text: "Hello", start: 0, end: 0.5), Word(text: "there.", start: 0.5, end: 1), Word(text: "Hi", start: 2.1, end: 2.4), Word(text: "!", start: 2.4, end: 2.5)]
        let turns = [Turn(start: 0, end: 1.5, speaker: "S2"), Turn(start: 2, end: 3, speaker: "S1")]
        let letters = speakerLetters(turns)
        #expect(letters == ["S2": "A", "S1": "B"])
        let lines = splitBySpeaker(Utterance(start: 0, end: 2.5, text: "Hello there. Hi!", words: words), turns: turns, letters: letters)
        #expect(lines.map(\.speaker) == ["A", "B"])
        #expect(lines.map(\.text) == ["Hello there.", "Hi!"])
        // No word times (SenseVoice): the stretch goes to whoever spoke most of it, not whoever was
        // speaking at its middle. Here A has 0–3 s and 8–14 s, B the 3–8 s that hold the middle.
        let around = [Turn(start: 0, end: 3, speaker: "S1"), Turn(start: 3, end: 8, speaker: "S2"), Turn(start: 8, end: 14, speaker: "S1")]
        let whole = splitBySpeaker(Utterance(start: 0, end: 14, text: "大家早上好。", words: []), turns: around, letters: speakerLetters(around))
        #expect(whole.map(\.speaker) == ["A"] && whole.map(\.text) == ["大家早上好。"])
    }

    /// Nemotron's pieces made into words: a word runs from its first piece to its last, and
    /// punctuation stays in the text without counting towards the time.
    @Test func wordTimesLeavePunctuationOut() {
        func piece(_ text: String, _ start: Double, _ end: Double) -> TimedPiece { TimedPiece(text: text, start: start, end: end) }
        // "▁" begins a word. The danda was written 1.2 s after the word it ends, once the next person had begun.
        let hindi = wordsWithMarksUntimed([piece("▁नम", 0.08, 0.16), piece("स्ते", 0.16, 0.24), piece("▁दोस्त", 0.4, 0.48), piece("ों", 0.48, 0.56), piece("।", 1.76, 1.84)])
        #expect(hindi.map(\.text) == ["नमस्ते", "दोस्तों।"])
        #expect(hindi.map(\.start) == [0.08, 0.4] && hindi.map(\.end) == [0.24, 0.56])
        // So the word stays with whoever said it: with the mark's time its middle (1.12 s) is in the next turn.
        let turns = [Turn(start: 0, end: 1, speaker: "S1"), Turn(start: 1, end: 3, speaker: "S2")]
        let lines = splitBySpeaker(Utterance(start: 0, end: 3, text: "नमस्ते दोस्तों। हाँ", words: hindi + [Word(text: "हाँ", start: 1.9, end: 2.1)]), turns: turns, letters: speakerLetters(turns))
        #expect(lines.map(\.speaker) == ["A", "B"] && lines.map(\.text) == ["नमस्ते दोस्तों।", "हाँ"])

        // A mark written as a word of its own goes on the word before it; one that comes first, on
        // the word after. The Arabic comma and question mark count as marks, and so does a bare "▁".
        let arabic = wordsWithMarksUntimed([piece("▁«", 0, 0.08), piece("▁شكرا", 0.16, 0.24), piece("▁،", 0.8, 0.88), piece("▁", 0.9, 0.98), piece("▁متى", 1.04, 1.12), piece("▁", 1.2, 1.28), piece("؟", 1.28, 1.36)])
        #expect(arabic.map(\.text) == ["«شكرا،", "متى؟"])
        #expect(arabic.map(\.start) == [0.16, 1.04] && arabic.map(\.end) == [0.24, 1.12])
        // Marks inside a word don't end it, and its time runs to its last piece that isn't one.
        let inside = wordsWithMarksUntimed([piece(" 3", 0, 0.08), piece(".", 0.08, 0.16), piece("5", 0.16, 0.24), piece("%", 0.9, 0.98), piece(" o", 1, 1.08), piece("'", 1.08, 1.16), piece("clock", 1.16, 1.24)])
        #expect(inside.map(\.text) == ["3.5%", "o'clock"] && inside.map(\.end) == [0.24, 1.24])
        // What isn't text is left out, nothing gives no words, and a stretch of marks alone keeps them, timed as written.
        #expect(wordsWithMarksUntimed([piece("<blank>", 0, 0.08), piece("▁hi", 0.08, 0.16), piece("<pad>", 0.16, 0.24)]).map(\.text) == ["hi"])
        #expect(wordsWithMarksUntimed([]).isEmpty && wordsWithMarksUntimed([piece("▁", 0, 0.08)]).isEmpty)
        let marks = wordsWithMarksUntimed([piece("▁.", 0.4, 0.48), piece(".", 0.48, 0.56), piece("▁?", 0.8, 0.88)])
        #expect(marks.map(\.text) == ["..?"] && marks.map(\.start) == [0.4] && marks.map(\.end) == [0.88])
    }

    /// Jargon put right in a stretch's text: every word keeps its time, and a term takes the time of
    /// the words it stands in for.
    @Test func jargonKeepsWordTimes() {
        func word(_ text: String, _ start: Double, _ end: Double) -> Word { Word(text: text, start: start, end: end) }
        let heard = [word("We", 0, 0.2), word("use", 0.2, 0.5), word("a", 0.5, 0.6), word("kismet,", 0.6, 1.1), word("and", 1.3, 1.5), word("Gravitor.", 1.5, 2.1)]
        let put = respelled(heard, as: "We use Akismet, and Gravatar.")
        #expect(put.map(\.text) == ["We", "use", "Akismet,", "and", "Gravatar."])
        #expect(put.map(\.start) == [0, 0.2, 0.5, 1.3, 1.5] && put.map(\.end) == [0.2, 0.5, 1.1, 1.5, 2.1])
        // Nothing changed: the words as they were.
        #expect(respelled(heard, as: "We use a kismet, and Gravitor.").map(\.text) == heard.map(\.text))

        // The words put in for a run of misheard ones are one word as far as voices go, so a name
        // isn't split between two people: here at the start and the end of a stretch, three words
        // becoming two, with a word said twice in between.
        let names = [word("jane", 0, 0.4), word("dough", 0.4, 0.9), word("said", 1, 1.2), word("said", 1.2, 1.4), word("ask", 2, 2.2), word("rich", 2.2, 2.4), word("hard", 2.4, 2.6), word("row", 2.6, 3)]
        let named = respelled(names, as: "Jane Doe said said ask Richard Roe")
        #expect(named.map(\.text) == ["Jane Doe", "said", "said", "ask", "Richard Roe"])
        #expect(named.map(\.start) == [0, 1, 1.2, 2, 2.2] && named.map(\.end) == [0.9, 1.2, 1.4, 2.2, 3])
        let turns = [Turn(start: 0, end: 2.3, speaker: "S1"), Turn(start: 2.3, end: 3, speaker: "S2")]
        let lines = splitBySpeaker(Utterance(start: 0, end: 3, text: "Jane Doe said said ask Richard Roe", words: named), turns: turns, letters: speakerLetters(turns))
        // "Richard Roe" straddles the change of voice: it goes whole to whoever was speaking at its middle.
        #expect(lines.map(\.text) == ["Jane Doe said said ask", "Richard Roe"] && lines.map(\.speaker) == ["A", "B"])
        // A word of the term that was heard right keeps its own time.
        #expect(respelled([word("Richard", 2.2, 2.6), word("row", 2.6, 3)], as: "Richard Roe").map(\.start) == [2.2, 2.6])

        // Text that isn't these words with a run swapped (it never should be) still gives back every
        // word of it once, in order, rather than losing or repeating any.
        #expect(respelled(heard, as: "Akismet").map(\.text) == ["Akismet"])
        // No words to take times from: none are made up, and the stretch goes to one voice whole.
        #expect(respelled([], as: "Akismet").isEmpty)
        #expect(respelled(heard, as: "Well we use a kismet, and Gravitor. Yes").map(\.text).joined(separator: " ") == "Well we use a kismet, and Gravitor. Yes")
    }

    /// A name is only suggested when it was said: a small model asked for one will sometimes invent it.
    @Test func suggestedNames() async throws {
        let transcript = "John Doe (recorder): Joe Bloggs, where are we with pricing?\nSpeaker A: Nearly there.\nSpeaker B: I agree with Joe Bloggs."
        let reply = #"{"speakers":[{"speaker":"Speaker A","name":"Joe Bloggs","quote":"Joe Bloggs, where are we"},{"speaker":"B","name":"Richard Roe","quote":null},{"speaker":"C","name":"John","quote":"x"},{"speaker":"Z","name":"Joe Bloggs","quote":"x"}]}"#
        let names = namesIn(reply, unknown: ["A", "B", "C"], transcript: transcript, myName: "John Doe")
        // B's name was never said, C's is your own, and Z wasn't asked about.
        #expect(names == ["A": Suggestion(name: "Joe Bloggs", how: .transcript, detail: "Joe Bloggs, where are we")])
        #expect(namesIn(#"{"speakers":[{"speaker":"A","name":"null","quote":"null"},{"speaker":"B","name":"Speaker B","quote":null}]}"#, unknown: ["A", "B"], transcript: transcript, myName: "John Doe").isEmpty)
        // Said means said as a word: "Smith" isn't in "blacksmith", and "Roe" isn't in "throes". A name in two parts is.
        let said = "John Doe (recorder): Joe Bloggs, the blacksmith is here.\nSpeaker A: The work is in its final throes.\nSpeaker B: Fine."
        let made = #"{"speakers":[{"speaker":"A","name":"Smith","quote":null},{"speaker":"B","name":"Roe","quote":null},{"speaker":"C","name":"Joe Bloggs","quote":"Joe Bloggs, the blacksmith"}]}"#
        #expect(namesIn(made, unknown: ["A", "B", "C"], transcript: said, myName: "John Doe").mapValues(\.name) == ["C": "Joe Bloggs"])
        // Chinese and Japanese names have no spaces around them: said as written is enough.
        let chinese = "John Doe (recorder): 张三，定价怎么样了？\nSpeaker A: 快好了。"
        let guessed = #"{"speakers":[{"speaker":"A","name":"张三","quote":"张三，定价"},{"speaker":"B","name":"李四","quote":null}]}"#
        #expect(namesIn(guessed, unknown: ["A", "B"], transcript: chinese, myName: "John Doe").mapValues(\.name) == ["A": "张三"])

        // From a processed recording: the voice nobody recognised gets its name, one that was recognised keeps its own.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-names-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let known = Suggestion(name: "Jane Doe", how: .voice, detail: "voice match 0.81")
        let analysis = Analysis(title: "Pricing", startedAt: "2026-11-10T14:00:00.000Z", endedAt: "2026-11-10T14:25:00.000Z",
                                lines: [Line(speaker: me, start: 1, end: 3, text: "Joe Bloggs, where are we with pricing?"), Line(speaker: "A", start: 4, end: 6, text: "Nearly there."),
                                        Line(speaker: "B", start: 7, end: 9, text: "Good.")],
                                speakers: [SpeakerInfo(id: "A", seconds: 40, embedding: nil, suggestion: nil, quotes: []),
                                           SpeakerInfo(id: "B", seconds: 30, embedding: nil, suggestion: known, quotes: [])],
                                echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: voiceprintModel)
        try encodeJSON(analysis).write(to: dir.appendingPathComponent("analysis.json"), atomically: true, encoding: .utf8)
        #expect(hasUnnamedVoices(dir))
        let server = try await StandIn.model { _ in #"{"speakers":[{"speaker":"A","name":"Joe Bloggs","quote":"Joe Bloggs, where are we"},{"speaker":"B","name":"Joe Bloggs","quote":null}]}"# }
        await suggestNames(dir, config: server.config)
        let named = try readJSON(Analysis.self, dir.appendingPathComponent("analysis.json"))
        #expect(named.speakers.map(\.suggestion?.name) == ["Joe Bloggs", "Jane Doe"] && named.warnings.isEmpty && !hasUnnamedVoices(dir))
        let asked = try #require(server.requests.first)
        #expect(asked.messages.user.contains("John Doe (recorder): Joe Bloggs, where are we with pricing?\nSpeaker A: Nearly there.\nJane Doe: Good."))
        #expect(asked.messages.user.contains("Unidentified speakers: Speaker A\n") && asked.json["response_format"] != nil)
        #expect(asked.leavesSampling)

        // The model is shown "Jane Doe:" before the recognised voice's lines. That's a label, not something
        // said: it doesn't make Jane Doe a name the other voice can be given.
        try encodeJSON(analysis).write(to: dir.appendingPathComponent("analysis.json"), atomically: true, encoding: .utf8)
        let echoes = try await StandIn.model { _ in #"{"speakers":[{"speaker":"A","name":"Jane Doe","quote":null}]}"# }
        await suggestNames(dir, config: echoes.config)
        #expect(try readJSON(Analysis.self, dir.appendingPathComponent("analysis.json")).speakers.map(\.suggestion?.name) == [nil, "Jane Doe"])

        // A model that can't be reached is noted for the review screen, and the analysis is left as it was.
        try encodeJSON(analysis).write(to: dir.appendingPathComponent("analysis.json"), atomically: true, encoding: .utf8)
        let broken = try await StandIn { _ in StandIn.Response(status: 500, body: Data("no".utf8)) }
        await suggestNames(dir, config: broken.config)
        let skipped = try readJSON(Analysis.self, dir.appendingPathComponent("analysis.json"))
        #expect(skipped.speakers[0].suggestion == nil && skipped.warnings.isEmpty && skipped.nameSuggestionError?.isEmpty == false)
    }

    /// The steps the processing screen counts, and what it calls each. Getting the speech models
    /// ready comes before the first of them and counts as step 1.
    @Test func stages() {
        #expect(AnalysisStage.steps.map(\.number) == [1, 2, 3, 4, 5])
        #expect(AnalysisStage.steps.map(\.title) == ["Transcribing your microphone", "Transcribing the call audio", "Telling voices apart",
                                                     "Matching voices", "Suggesting names from the conversation"])
        #expect(AnalysisStage.allCases.filter { !$0.isStep } == [.downloadingModels, .loadingModels])
        #expect(AnalysisStage.downloadingModels.number == 1 && AnalysisStage.loadingModels.number == 1)
        #expect(AnalysisStage.downloadingModels.title == "Downloading speech models (about 500 MB, first run only)")
        #expect(LiveStage.listening.title == "Listening" && LiveStage.loadingModels.title == "Loading the speech models")
    }

    /// What stopped an analysis is said by kind, so the screen doesn't have to guess from the message.
    @Test func failuresByKind() async throws {
        // No call.json or meta.json: the recording's own details can't be read.
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-analysis-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: empty) }
        do {
            try await analyse(empty, config: Config.defaults(), voiceprints: empty.appendingPathComponent("voiceprints.json")) { _ in }
            Issue.record("An analysis with nothing to read should fail")
        } catch {
            #expect(analysisFailure(error) == .unreadableRecording && !error.localizedDescription.isEmpty)
        }
        // Its details are there and its tracks aren't: missing audio, found before any model is loaded,
        // where it used to be taken for silence and come out as a call with nothing said.
        try encodeJSON(CallInfo(title: "Weekly sync", startedAt: "2026-11-10T14:00:00.000Z")).write(to: empty.appendingPathComponent("call.json"), atomically: true, encoding: .utf8)
        try encodeJSON(RecorderMeta(startedAt: "2026-11-10T14:00:00Z", endedAt: "2026-11-10T14:30:00Z", micOffset: 0, systemOffset: 0))
            .write(to: empty.appendingPathComponent("meta.json"), atomically: true, encoding: .utf8)
        for track in ["mic.pcm", "system.pcm"] {
            do {
                try await analyse(empty, config: Config.defaults(), voiceprints: empty.appendingPathComponent("voiceprints.json")) { _ in }
                Issue.record("An analysis without its \(track) should fail")
            } catch {
                #expect(analysisFailure(error) == .missingAudio)
            }
            // The microphone's track turns up; the call audio's is still missing.
            try Data(count: 3200).write(to: empty.appendingPathComponent(track))
            if track == "system.pcm" { break }
        }
        #expect(!FileManager.default.fileExists(atPath: empty.appendingPathComponent("analysis.json").path))
        #expect(analysisFailure(OatcakeError("anything else")) == .other)
    }

    /// A recording whose recorder went without saying where a track starts says so in Who's who.
    @Test func interruptedRecordingsWarn() {
        let finished = RecorderMeta(startedAt: "2026-11-10T14:00:00Z", endedAt: "2026-11-10T14:30:00Z", micOffset: 0.2, systemOffset: 0.1)
        #expect(warnings(finished).isEmpty)
        #expect(warnings(with(finished) { $0.interrupted = true }).count == 1)
        // A transcript made without the jargon, because its model couldn't be had, says so in review.
        #expect(warnings(finished, jargonMissed: true).count == 1 && warnings(finished, jargonMissed: true)[0].contains("without your jargon"))
        #expect(warnings(with(finished) { $0.interrupted = true }, jargonMissed: true).count == 2)
    }

    /// A track the recorder had to fill with silence for a second or more says so in Who's who: what
    /// the Mac skipped and what there was no room for are counted together, a track at a time.
    @Test func lostAudioWarns() {
        let whole = RecorderMeta(startedAt: "2026-11-10T14:00:00Z", endedAt: "2026-11-10T14:30:00Z", micOffset: 0.2, systemOffset: 0.1)
        // A skipped cycle or two isn't worth saying, on either track or both.
        #expect(lostAudioWarning(with(whole) { $0.micSkipped = 0.04; $0.systemSkipped = 0.6; $0.systemDropped = 0.3 }) == nil)
        let mic = with(whole) { $0.micSkipped = 0.5; $0.micDropped = 11.6 }
        #expect(lostAudioWarning(mic) == "The recording is missing about 12 seconds of your microphone: the Mac couldn’t keep up for a moment. What was said then isn’t in the transcript.")
        let both = with(mic) { $0.systemDropped = 95 }
        #expect(lostAudioWarning(both)?.contains("about 12 seconds of your microphone and 1 minute of the call’s audio:") == true)
        // With the others, between a recording that stopped and a transcript without its jargon.
        let all = warnings(with(both) { $0.interrupted = true }, jargonMissed: true)
        #expect(all.count == 3 && all[1] == lostAudioWarning(both) && warnings(whole).isEmpty)
    }

    /// A voice with only a few seconds of speech goes to the voice with more that it sounds most like;
    /// with nobody speaking that long, every voice stays.
    @Test func smallVoicesFold() {
        let turns = [Turn(start: 0, end: 30, speaker: "s1"), Turn(start: 30, end: 33, speaker: "s2"), Turn(start: 33, end: 60, speaker: "s3"),
                     Turn(start: 60, end: 61, speaker: "s2"), Turn(start: 61, end: 63, speaker: "s4"), Turn(start: 63, end: 64, speaker: "s5")]
        // s2 sounds like s3 and s4 like s1; s5 has no fingerprint, so there's nothing to match it by.
        let prints: [String: [Float]] = ["s1": [1, 0, 0], "s2": normalise([0.1, 0.9, 0]), "s3": [0, 1, 0], "s4": normalise([0.9, 0.2, 0.1])]
        let (folded, kept) = foldSmallVoices(turns, prints: prints)
        #expect(folded.map(\.speaker) == ["s1", "s3", "s3", "s3", "s1", "s5"])
        #expect(folded.map(\.start) == turns.map(\.start) && Set(kept.keys) == ["s1", "s3"])
        let short = turns.filter { $0.end - $0.start < 5 }
        let (unchanged, all) = foldSmallVoices(short, prints: prints)
        #expect(unchanged.map(\.speaker) == short.map(\.speaker) && all.count == prints.count)
    }

    /// An analysis.json written by 0.4.1 has no nameSuggestionError; it said the same as a warning.
    /// (The JSON is in the shape 0.4.1's encoder wrote, made up here.)
    @Test func olderAnalysisFiles() throws {
        let older = #"""
            {"echoLinesRemoved":0,"embeddingModel":"wespeaker-v2","endedAt":"2026-11-05T15:00:00.000Z","lines":[],
             "speakers":[],"startedAt":"2026-11-05T14:00:00.000Z","title":"Weekly sync",
             "warnings":["Name suggestions skipped: The model couldn’t be reached.","Something else"]}
            """#
        let read = try JSONDecoder().decode(Analysis.self, from: Data(older.utf8))
        #expect(read.nameSuggestionError == "The model couldn’t be reached." && read.warnings == ["Something else"])
        // Written again, it reads back the same.
        let again = try JSONDecoder().decode(Analysis.self, from: Data(try encodeJSON(read).utf8))
        #expect(again.nameSuggestionError == read.nameSuggestionError && again.warnings == read.warnings && again.title == "Weekly sync")
    }

    /// What the helpers print for the app, a line at a time: each survives the trip, and a line that
    /// says only some of it reads with the rest left out.
    @Test func linesFromTheHelpers() throws {
        func line(_ value: some Encodable) throws -> String { String(decoding: try JSONEncoder().encode(value), as: UTF8.self) }
        let step = try JSONDecoder().decode(AnalysisProgress.self, from: Data(try line(AnalysisProgress(stage: .transcribingCall, fraction: 0.5)).utf8))
        #expect(step == AnalysisProgress(stage: .transcribingCall, fraction: 0.5))
        let failed = try JSONDecoder().decode(AnalysisProgress.self, from: Data(try line(AnalysisProgress(error: "No models", failure: .speechModels)).utf8))
        #expect(failed.failure == .speechModels && failed.error == "No models")
        #expect(!(try line(AnalysisProgress(done: true))).contains("\n"))
        #expect(try JSONDecoder().decode(AnalysisProgress.self, from: Data(#"{"done":true}"#.utf8)) == AnalysisProgress(done: true))
        #expect(try JSONDecoder().decode(AnalysisProgress.self, from: Data(#"{"error":"No such file"}"#.utf8)).error == "No such file")
        #expect((try? JSONDecoder().decode(AnalysisProgress.self, from: Data("Loading model…".utf8))) == nil)

        let said = LiveTranscriptLine(track: .system, start: 12.5, end: 14, text: "Shall we start?")
        let event = try JSONDecoder().decode(LiveEvent.self, from: Data(try line(LiveEvent(line: said)).utf8))
        #expect(event.line == said && event.stage == nil && event.error == nil)
        #expect(try JSONDecoder().decode(LiveEvent.self, from: Data(try line(LiveEvent(stage: .listening)).utf8)) == LiveEvent(stage: .listening))
        #expect(try JSONDecoder().decode(LiveEvent.self, from: Data(#"{"error":"The speech models couldn’t be loaded"}"#.utf8)).error != nil)
    }

    /// With several people on the microphone, its voices take the letters after the call's, and its
    /// lines are split between them as the call's are.
    @Test func microphoneVoicesFollowTheCalls() {
        let call = [Turn(start: 0, end: 5, speaker: "S1"), Turn(start: 5, end: 9, speaker: "S2")]
        let mic = [Turn(start: 10, end: 14, speaker: "S2"), Turn(start: 14, end: 20, speaker: "S1")]
        let letters = speakerLetters(call)
        let micLetters = speakerLetters(mic, from: letters.count)
        #expect(letters == ["S1": "A", "S2": "B"] && micLetters == ["S2": "C", "S1": "D"])
        let words = [Word(text: "Shall", start: 10, end: 10.4), Word(text: "we?", start: 10.4, end: 11), Word(text: "Yes.", start: 15, end: 15.5)]
        let lines = splitBySpeaker(Utterance(start: 10, end: 15.5, text: "Shall we? Yes.", words: words), turns: mic, letters: micLetters)
        #expect(lines.map(\.speaker) == ["C", "D"] && lines.map(\.text) == ["Shall we?", "Yes."])
    }

    /// A voice on the microphone that sounds like one of the call's, with no more talking than it, is
    /// the call coming out of the speakers, and goes; the people in the room stay. Made-up
    /// fingerprints: the score is the cosine between them.
    @Test func echoVoicesGo() {
        let unit = { (degrees: Double) -> [Float] in [Float(cos(degrees * .pi / 180)), Float(sin(degrees * .pi / 180))] }
        let call = ["A": unit(0), "B": unit(90)]
        // C is A's echo (0.94), D B's (cos 40° = 0.77), E someone in the room (0.26 at best: cos 75°).
        let mic = ["C": unit(20), "D": unit(130), "E": unit(-75)]
        let seconds = ["A": 300.0, "B": 120, "C": 40, "D": 12, "E": 200]
        #expect(echoVoices(mic, call: call, seconds: seconds) == ["C", "D"])
        // Just short of the bar a voice match needs stays.
        #expect(echoVoices(["C": unit(54)], call: ["A": unit(0)], seconds: seconds).isEmpty)
        #expect(echoVoices(["C": unit(52)], call: ["A": unit(0)], seconds: seconds) == ["C"])
        // No call audio: nothing on the microphone is an echo of it.
        #expect(echoVoices(mic, call: [:], seconds: seconds).isEmpty)
        // Someone in the room also heard a little on the call side talks more on the microphone than
        // there: they stay. Against a call voice split in two, the two together count.
        #expect(echoVoices(["E": unit(10)], call: ["A": unit(0)], seconds: ["A": 24, "E": 81]).isEmpty)
        #expect(echoVoices(["E": unit(10)], call: ["A": unit(0), "B": unit(20)], seconds: ["A": 50, "B": 40, "E": 81]) == ["E"])
    }

    /// An analysis.json written before the microphone could be split reads with every voice the call's.
    @Test func voicesFromBeforeTheMicrophoneWasSplit() throws {
        let older = #"{"id":"A","seconds":40,"quotes":[]}"#
        #expect(try JSONDecoder().decode(SpeakerInfo.self, from: Data(older.utf8)).microphone == nil)
        let mic = SpeakerInfo(id: "C", seconds: 40, embedding: [1, 0], suggestion: nil, quotes: [], microphone: true)
        #expect(try JSONDecoder().decode(SpeakerInfo.self, from: Data(try encodeJSON(mic).utf8)) == mic)
    }

    /// A call with more voices than letters doesn't give two of them the same one.
    @Test func lettersPastZ() {
        #expect([0, 1, 25, 26, 27, 51, 52, 701, 702].map(speakerLetter) == ["A", "B", "Z", "AA", "AB", "AZ", "BA", "ZZ", "AAA"])
        let turns = (0..<30).map { Turn(start: Double($0), end: Double($0) + 0.5, speaker: "s\($0)") }
        let letters = speakerLetters(turns)
        #expect(Set(letters.values).count == 30 && letters["s0"] == "A" && letters["s26"] == "AA")
    }

    /// A proxy's failure is found however it arrives: bare, as FluidAudio passes on URLSession's
    /// (#390), inside a Foundation error, inside an error enum's associated values (FluidAudio's
    /// DownloadError.downloadFailed) or the analysis's own wrapper. A connection that just failed isn't one.
    @Test func proxyFailures() {
        let https = NSError(domain: "kCFErrorDomainCFNetwork", code: 310)
        #expect(isProxyFailure(https))
        for code in [306, 307, 311] { #expect(isProxyFailure(NSError(domain: "kCFErrorDomainCFNetwork", code: code))) }
        #expect(isProxyFailure(NSError(domain: NSURLErrorDomain, code: NSURLErrorUnknown, userInfo: [NSUnderlyingErrorKey: https])))
        #expect(isProxyFailure(DownloadFailure.downloadFailed(path: "parakeet/Encoder.mlmodelc", underlying: https)))
        #expect(isProxyFailure(AnalysisError(failure: .speechModels, underlying: DownloadFailure.downloadFailed(path: "x", underlying: https))))

        #expect(!isProxyFailure(NSError(domain: "kCFErrorDomainCFNetwork", code: -1004)))
        #expect(!isProxyFailure(URLError(.cannotConnectToHost)))
        #expect(!isProxyFailure(NSError(domain: "kCFErrorDomainCFNetwork", code: 308)))
        #expect(!isProxyFailure(DownloadFailure.downloadFailed(path: "x", underlying: URLError(.notConnectedToInternet))))
    }

    /// The helper says a proxy stopped it in a word the app reads.
    @Test func proxyFailureTravels() throws {
        let line = try JSONEncoder().encode(AnalysisProgress(error: "stopped", failure: .proxy))
        #expect(try JSONDecoder().decode(AnalysisProgress.self, from: line).failure == .proxy)
    }

    /// A load that never comes back is given up on, and said as that. It holds its thread, as a load
    /// stuck in Core ML would, and pays no attention to being cancelled.
    @Test func aLoadThatNeverReturnsIsGivenUpOn() async throws {
        let never = DispatchSemaphore(value: 0)
        // Let go once the test is over, so the tests after it have the thread back.
        defer { never.signal() }
        @Sendable func hold() -> Int {
            never.wait()
            return 0
        }
        do {
            _ = try await givingUp(after: 0.3, every: 0.05, unlessChanging: { 0 }) { hold() }
            Issue.record("It was waited for")
        } catch {
            #expect(analysisFailure(error) == .modelsStuck)
            #expect(error.localizedDescription.contains("still weren’t loaded"))
        }
    }

    /// A load that's only slow isn't: one that takes longer than the limit goes on for as long as more
    /// of the models keeps arriving. What the work gives, or throws, comes back as it is.
    @Test func aSlowLoadIsWaitedFor() async throws {
        let arrived = Locked<Int64>(0)
        let loaded = try await givingUp(after: 0.5, every: 0.02, unlessChanging: { arrived.value }) {
            for _ in 0..<40 {
                try await Task.sleep(for: .milliseconds(30))
                arrived.value += 1
            }
            return "loaded"
        }
        #expect(loaded == "loaded")
        #expect(try await givingUp(after: 60, every: 30, unlessChanging: { 0 }) { 7 } == 7)
        await #expect(throws: OatcakeError("Not on this Mac.")) {
            try await givingUp(after: 60, every: 30, unlessChanging: { 0 }) { () -> Int in throw OatcakeError("Not on this Mac.") }
        }
        // Several times the longest first load reported for a model Oatcake has (6 and a half minutes).
        #expect(SpeechModels.loadLimit >= 8 * 6.5 * 60)
    }
}

/// Shaped like FluidAudio's DownloadError, which the tests don't import.
private enum DownloadFailure: Error {
    case downloadFailed(path: String, underlying: Error)
}
